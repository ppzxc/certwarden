# `certbridge` 기술 스펙 문서 (v0.1 Draft)

> 멀티노드 환경에서 `etcd` 분산 락(리더 선출)으로 중복 ACME 검증을 방지하고, `acme.sh` 기반 인증서 발급·갱신 후 대상 게이트웨이/프록시로 인증서를 자동 반영하는 컨테이너 오케스트레이션 도구 스펙입니다.

---

## 1. 프로젝트 개요 및 네이밍

* **프로젝트명:** `certbridge` (CLI 바이너리 및 컨테이너 서비스명: `certbridge`)
* **목적:** 물리/가상 멀티노드 환경에서 여러 노드가 동시에 ACME 챌린지(DNS-01)를 수행해 발생하는 레코드 충돌 및 레이트 리밋 소모를 막고, 리더 1대만 갱신을 수행한 뒤 결과를 타겟 프록시/게이트웨이에 일관되게 배포합니다.
* **핵심 설계 원칙:**
1. **엔진 버전 고정(Pinning):** `acme.sh` 및 `etcdctl` 버전을 명시적으로 고정해 예기치 않은 업스트림 변경으로 인한 장애를 예방합니다.
2. **관심사 분리:** 코어 실행기(`bin/`, `lib/`)와 락 백엔드·배포 타겟 어댑터(`plugins/`)를 분리합니다.
3. **멱등성 및 안전성:** 만료 잔여일 사전 확인, `set -eu` 엄격 모드, 민감정보(API 토큰·관리자 키) 런타임 주입을 준수합니다.



---

## 2. 표준 프로젝트 구조

POSIX `sh` 기반의 모듈형 셸 프로젝트 표준을 따르며, Docker 이미지 빌드와 로컬 테스트(`bats`)를 모두 수용합니다.

```text
certbridge/
├── bin/
│   └── certbridge                 # 메인 진입점 (인자 파싱, 라이프사이클 실행, 종료 코드 반환)
├── lib/
│   ├── common.sh                  # 로깅(stdout/stderr), 필수 바이너리 점검, 환경변수 검증
│   ├── lock.sh                    # 락 백엔드 추상화 (LOCK_BACKEND 기반 위임)
│   └── acme.sh                    # 만료일 확인 및 acme.sh --issue / --cron 실행 래퍼
├── plugins/
│   ├── lock/
│   │   └── etcd.sh                # etcdctl lock / Lease 기반 리더 선출 드라이버 (v1 기본)
│   └── deploy/
│       └── apisix.sh              # APISIX Admin API (PUT /apisix/admin/ssls/{id}) 배포 훅
├── conf/
│   └── certbridge.env.example     # 설정 및 환경변수 예시 템플릿
├── tests/
│   ├── lock_test.bats             # 락 획득/충돌/해제 단위 테스트
│   └── deploy_apisix_test.bats    # 인증서 체인 포맷 및 Admin API 페이로드 검증 테스트
├── Dockerfile                     # 고정 버전 acme.sh + etcdctl + certbridge 패키징
├── docker-compose.yml             # 3노드 공통 서비스 정의 (network_mode: host 기준)
└── README.md

```

### 구조 규칙 요약

* `lib/*.sh`와 `plugins/**/*.sh`는 **함수 정의만 제공**하며, 단독 실행 시 부작용(Side Effect)이 없도록 작성합니다.
* 내부 변수 및 함수에는 `_cb_` 접두사를 부여해 전역 네임스페이스 충돌을 방지합니다.
* 모든 시크릿(`CF_Token`, `APISIX_ADMIN_KEY` 등)은 코드나 이미지에 포함하지 않고 환경변수/시크릿 파일로만 주입합니다.

---

## 3. 첫 번째 목표 (MVP v0.1): 3노드 `APISIX + etcd` + `Cloudflare DNS-01`

### 3.1 대상 환경 및 범위

* **인프라:** 물리 3노드 Docker 환경, 노드별 `APISIX` 및 `etcd` 클러스터 구성
* **챌린지 방식:** Cloudflare API(`dns_cf`)를 통한 `DNS-01` 인증(인바운드 80/443 포트 개방 불필요, 와일드카드 및 SAN 지원)
* **배포 타겟:** Apache APISIX Admin API (`/apisix/admin/ssls/{id}`)를 통한 SSL 인증서 교체(`fullchain` + `key` + `snis`)

### 3.2 동작 시나리오 (실행 흐름)

1. **스케줄 트리거:** 3노드의 `certbridge` 컨테이너가 주기적(예: `supercronic` 또는 `crond` 기반 일 1~2회, 노드별 랜덤 지터 적용)으로 `certbridge run-cycle`을 호출합니다.
2. **리더 선출 (`LOCK_BACKEND=etcd`):**
* `etcd` 락 키(기본값 `/locks/certbridge/default`) 선점을 시도합니다.
* 이미 다른 노드가 락을 보유 중이면 대기하지 않고 즉시 정상 종료(`exit 0`, 스킵 로그 기록)합니다.
* 락을 획득한 **단 1개 노드만 리더**로 승격되며, 작업 완료 또는 종료 시 락을 해제합니다.


3. **갱신 필요 여부 판단:**
* APISIX Admin API에서 대상 SSL 리소스의 현재 만료 시각(`validity_end`)을 조회합니다.
* 잔여 유효기간이 설정 임계치(기본값 `30`일)를 초과하면 불필요한 ACME 호출을 생략합니다.


4. **인증서 발급/갱신 및 전파:**
* 잔여기간이 임계치 이하이거나 최초 발급 대상이면 `acme.sh`로 `DNS-01` 검증 및 발급/갱신을 수행합니다.
* `plugins/deploy/apisix.sh`가 `fullchain` 인증서와 개인키를 JSON 이스케이프해 `PUT /apisix/admin/ssls/{id}`로 전송하고, `etcd`를 통해 3노드 APISIX 전체에 반영합니다.



### 3.3 MVP 핵심 환경변수 스펙

| 변수명 | 필수 | 기본값 | 설명 |
| --- | --- | --- | --- |
| `LOCK_BACKEND` | 예 | `etcd` | 리더 선출 백엔드 드라이버명 (`plugins/lock/<값>.sh`) |
| `DEPLOY_TARGET` | 예 | `apisix` | 인증서 배포 타겟 드라이버명 (`plugins/deploy/<값>.sh`) |
| `DOMAINS` | 예 | - | 쉼표(`,`)로 구분된 대상 도메인 목록 (예: `*.example.com,example.com`) |
| `CF_Token` | 예 | - | Cloudflare DNS 편집 권한 API 토큰 |
| `RENEW_THRESHOLD_DAYS` | 아니오 | `30` | 만료일 기준 갱신 트리거 잔여 일수 |
| `ETCD_ENDPOINTS` | 예(`etcd`) | `[http://127.0.0.1:2379](http://127.0.0.1:2379)` | 락 제어용 `etcd` 엔드포인트 목록 |
| `ETCD_LOCK_KEY` | 아니오 | `/locks/certbridge` | 분산 락 키 경로 |
| `APISIX_ADMIN_URL` | 예(`apisix`) | - | 대상 SSL 리소스 URL (예: `[http://127.0.0.1:9180/apisix/admin/ssls/1](http://127.0.0.1:9180/apisix/admin/ssls/1)`) |
| `APISIX_ADMIN_KEY` | 예(`apisix`) | - | APISIX Admin API 인증 키 |
| `APISIX_SNIS` | 아니오 | 대표 도메인 | APISIX SSL `snis` JSON 배열 문자열 |

### 3.4 MVP 완료 기준 (Definition of Done)

* 3노드 동시 실행 시 1개 노드만 리더로 동작하고 나머지 2노드는 충돌 없이 스킵됨.
* 리더 노드 장애 시 다음 주기에서 잔여 노드가 리더를 인계받아 정상 갱신 수행.
* 갱신 완료 후 3개 APISIX 노드 모두 신규 인증서 체인을 서빙함.
* `ghcr.io/<owner>/certbridge`에 고정 버전 태그 이미지 빌드·배포 파이프라인 확보.

---

## 4. 추후 확장 구조 (v0.2+)

코어 실행 흐름(`락 획득 → 만료 확인 → 인증서 발급/갱신 → 배포`)을 유지한 채, **플러그인 규격**만 확장하여 다양한 인프라와 프록시를 지원합니다.

### 4.1 확장 디렉터리 구조

```text
certbridge/
├── bin/
│   └── certbridge
├── lib/
│   ├── common.sh
│   ├── lock.sh
│   ├── acme.sh
│   └── cert_store.sh              # (v0.2+) 중앙/공유 인증서 상태·아티팩트 관리 헬퍼
├── plugins/
│   ├── lock/
│   │   ├── etcd.sh                # v0.1
│   │   └── redis.sh               # (v0.2+) Redis/Valkey SET NX PX 기반 분산 락
│   └── deploy/
│       ├── apisix.sh              # v0.1
│       ├── traefik.sh             # (v0.2+) Traefik 파일 프로바이더 / 동적 설정 배포
│       └── nginx_api.sh           # (v0.3+) 외부 프록시/스토리지 확장 예시
└── docs/
    ├── target-apisix.md
    └── target-traefik.md

```

### 4.2 드라이버 인터페이스 계약 (Plugin Contract)

새 락 백엔드나 배포 타겟을 추가할 때 코어(`bin/certbridge`, `lib/acme.sh`)를 수정하지 않도록 함수 시그니처를 표준화합니다.

#### (1) Lock 드라이버 (`plugins/lock/<backend>.sh`)

* `cb_lock_acquire <lock_name> <ttl_sec>`: 분산 락 획득 시도. 성공 시 `0`, 이미 점유 중이면 `1`, 오류 시 `2` 반환.
* `cb_lock_release <lock_name>`: 보유한 락 해제.

#### (2) Deploy 드라이버 (`plugins/deploy/<target>.sh`)

* `cb_deploy_get_expiry_epoch`: 현재 타겟에 반영된 인증서의 만료 Unix 타임스탬프(초)를 `stdout`으로 출력(조회 불가 시 `0`).
* `cb_deploy_apply <domain> <key_path> <cert_path> <ca_path> <fullchain_path>`: 발급·갱신된 인증서 및 개인키를 타겟 환경에 반영하고 리로드/전파 수행.

### 4.3 주요 확장 타겟 로드맵

* **Traefik (`DEPLOY_TARGET=traefik`):** API 직접 주입이 아닌 **파일 기반 반영**이 중심이므로, 갱신된 `fullchain`·`key` 파일을 Traefik 동적 설정 디렉터리에 원자적(임시 파일 생성 후 `mv`)으로 배치해 핫리로드 오작동을 방지합니다. 멀티노드 파일 동기화 방식(공유 볼륨 또는 노드별 경로 지정)을 타겟 설정으로 명시합니다.
* **락 백엔드 다변화 (`LOCK_BACKEND=redis` 등):** `etcd`가 없는 환경에서도 쓸 수 있도록 TTL 기반 원자적 선점(`SET NX PX`) 드라이버를 추가하되, 기본값과 1순위 권장 백엔드는 `etcd`로 유지합니다.
* **관측성 및 알림 훅:** 갱신 성공·실패 및 락 경합 이벤트를 구조화 로그로 남기고, 실패 시 웹훅/메신저 알림을 붙일 수 있는 선택적 사후 훅(`POST_HOOK`)을 추가합니다.
