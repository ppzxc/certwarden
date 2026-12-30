# certwarden

[English](README.md) | **한국어**

> 이 문서는 [README.md](README.md)의 한국어 번역입니다. 내용이 다르면 영어 원본을 따릅니다.

Certwarden은 **Node**들 사이에서 인증서를 지키는 도구다. 하나의 **Domain set**에
대한 **Certificate** 하나를 하나의 타겟 서비스에 유지한다. 첫 번째 지원 타겟은
etcd 잠금 백엔드를 사용하는 APISIX 클러스터이며, Traefik, Caddy, HAProxy 같은
추가 프록시 타겟이 계획되어 있다. 각 **Cycle**은 etcd를 통해 **Leader** 역할을
획득하려고 시도한다. **Leader**만 ACME DNS-01로 발급 또는 갱신하고 APISIX **SSL
resource**에 기록한다. 발급본은 배포 전에 저장되므로 나중의 **Cycle**이 다시
발급하지 않고 배포 전용 모드로 복구할 수 있다.

현재 구현되고 검증된 타겟은 `apisix`뿐이다. Docker 자산은 타겟별로 묶여 있어
향후 각 프록시가 자신의 이미지와 배포 템플릿을 가질 수 있다.

```text
docker/
  apisix/
    Dockerfile
    docker-compose.yml
    docker-compose.bridge.yml
    docker-compose.release.yml
    certwarden.env.example
```

APISIX `Dockerfile`은 `make test-image`, 두 E2E 하네스, 릴리스 워크플로가
사용하는 단일 이미지 정의다. 릴리스 작업은 `verify`가 통과한 뒤 그 Dockerfile을
다시 빌드하므로 업스트림 베이스 이미지나 APK 패키지가 바뀌면 게시된 digest가
CI에서 테스트한 이미지와 달라질 수 있다. 정확한 아티팩트 동일성이 중요하면 GitHub
Release 노트의 digest를 고정한다. `docker/apisix/docker-compose.yml`은 호스트당
**Node** 하나를 위한 host 네트워크 운영 템플릿이고,
`docker/apisix/docker-compose.release.yml`은 Certwarden 서비스만 소스 빌드 대신
게시된 이미지를 사용하도록 덮어쓴다. `tests/e2e/` 아래의 E2E 하네스는 자체
Compose 파일을 가진 별도의 일회용 테스트 토폴로지다.

## Node 하나 실행하기

아래 명령은 etcd를 사용하는 APISIX 타겟용이다. 저장소 루트에서 실행한다.
`docker/apisix/certwarden.env.example`을 추적되지 않는 `.env`로 복사하고 필요한
값을 채운다. 최소한 `CERTWARDEN_APISIX_ADMIN_KEY`가 필요하며, **Cycle**이 발급을
해야 하면 `CERTWARDEN_DOMAINS`, `CF_Token`, ACME 설정도 채운다.

소스 빌드 없이 게시된 릴리스 이미지를 실행하려면 릴리스 버전을 고정하고 릴리스
Compose 오버라이드를 사용한다.

```sh
export CERTWARDEN_VERSION=1.2.3
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml pull certwarden
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml up -d
docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml \
  -f docker/apisix/docker-compose.release.yml run --rm certwarden
```

게시된 이미지는 `ghcr.io/ppzxc/certwarden`에 있다. 릴리스 작업은 정확한 버전
태그와 커밋 SHA 태그만 게시한다. 움직이는 major/latest 별칭은 게시하지 않으며,
이미 GitHub Release가 있는 태그는 다시 게시하지 않는다. 릴리스 노트와 작업
요약에도 변경 불가능한 digest를 출력한다.

GHCR 패키지가 아직 비공개라면 pull 전에 `read:packages` 권한이 있는 토큰으로
인증한다.

```sh
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u <github-user> --password-stdin
```

저장소 소유자는 GitHub 패키지 설정에서 패키지를 공개로 전환해 운영자가 로그인
없이 pull하게 할 수도 있다.

위의 `pull`, `up -d`, `run --rm certwarden` 명령은 서비스를 준비하고 한 번의
**Cycle**을 실행한다. 갱신이 계속 실행되도록 호스트 cron이나 systemd 타이머에서
일회성 **Cycle**을 예약한다. 예:

```sh
17 3 * * * cd /opt/certwarden && CERTWARDEN_VERSION=1.2.3 docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml -f docker/apisix/docker-compose.release.yml \
  run --rm certwarden
```

`up -d`는 `cycle` 프로필을 시작하지 않으므로, 예약 명령은 두 Compose 파일과
`CERTWARDEN_VERSION`을 모두 포함해야 한다.

**Cycle**은 하루에 한 번, **Node**마다 다른 시각에 예약한다. 발급이 필요한
**Cycle**은 실패할 때마다 새 주문을 넣을 수 있고, **Node**마다 시도가 더해진다.
Let's Encrypt는
[같은 이름 집합의 **Certificate**를 7일에 5장](https://letsencrypt.org/docs/rate-limits/)까지만
발급한다.

로컬 체크아웃에서 빌드하려면 이미지 빌드에 `third_party/acme.sh`가 있도록 고정된
서브모듈을 초기화한 뒤, 호스트 cron이나 systemd 타이머에서 한 번의 **Cycle**을
실행하도록 빌드·시작한다.

```sh
git submodule update --init --recursive
docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
```

소스 빌드용 예약 명령은 예를 들어 다음과 같다.

```sh
17 3 * * * cd /opt/certwarden && docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml run --rm certwarden
```

코드나 설정 키가 바뀐 뒤에는 `certwarden:node` 이미지가 호스트의 현재 `.env`와
맞도록 `docker compose --env-file .env -f docker/apisix/docker-compose.yml build
certwarden`을 다시 실행해야 한다. `cycle` Compose 프로필은 일회성 Certwarden
서비스를 `up -d`에서 제외한다. 각 **Node**에는 자체 호스트, etcd 멤버십, APISIX
인스턴스가 필요하다. 설정 참고는 `docker/apisix/certwarden.env.example`을 본다.

### 브릿지 네트워크 APISIX와 다중 Domain set HA

애플리케이션 서버가 외부 `backend` Docker 브릿지 네트워크에 격리돼 있을 때는
`docker/apisix/docker-compose.bridge.yml` 오버라이드를 함께 사용해 APISIX만
`frontend`/`backend` 네트워크에 붙이고 Admin API는 호스트 루프백 `127.0.0.1:9180`에
공개한다. 또한 어떤 사설 브릿지 게이트웨이 대역에서도 호스트 **Certwarden** 요청이
통과하도록 `allow_admin`에 RFC1918 대역을 포함하고 `admin_key_required: true`를
유지하므로, 브릿지 내 비신뢰 컨테이너에 `CERTWARDEN_APISIX_ADMIN_KEY`가 노출되지
않도록 관리해야 한다. 오버라이드는 `etcd` 클라이언트 포트를 `0.0.0.0:2379`에
바인딩하므로 호스트 방화벽으로 `2379`/`2380` 접근을 클러스터 **Node**로만
제한해야 한다.

여러 독립 **Domain set**을 전 **Node**에서 HA로 관리하려면 각 **SSL resource**마다
별도의 `CERTWARDEN_DOMAINS`, `CERTWARDEN_ETCD_LOCK_KEY`,
`CERTWARDEN_APISIX_ADMIN_URL`을 지정한 `*.env` 파일들을 한 디렉터리에 두고
`certwarden run-cycles <domain-sets-dir>`로 실행한다. 각 `.env`는 `set -aeu`를
켠 격리 자식 셸(`run-cycle`)로 실행되며, `INT`/`TERM` 수신 시 활성 자식에 `TERM`을
전달하고 대기한다(블로킹 훅까지 즉시 중단해야 할 때는 프로세스 그룹 단위로 종료).

> [!CAUTION]
> 만료 판단은 서빙 중인 **Certificate**의 `notAfter`만 검사하므로(ADR-0006),
> 스테이징 URL에서 프로덕션 URL로 바꾸더라도 90일 스테이징 **Certificate**가
> 이미 들어 있으면 **Renewal threshold** 전까지 `keep`된다. 따라서 스테이징
> 검증은 반드시 비서빙 테스트 **SSL resource**와 별도 락 키로 수행한 뒤 삭제하고,
> 기존 프록시 전환 시에는 유효한 운영 **Certificate**를 먼저 선적재하며, 전
> **Node** 전환 검증이 끝난 뒤에만 운영 **SSL resource**에 프로덕션
> `CERTWARDEN_ACME_SERVER`를 활성화한다.

### 실패 이벤트

**Cycle**이 실패하면 Certwarden은 stderr에 다음 형식으로 정확히 한 줄을 쓴다.

```text
CERTWARDEN_EVENT result=failed action=renew stage=acme rc=2 domains=example.com,*.example.com
```

로그 수집기가 `CERTWARDEN_EVENT result=failed`로 시작하는 줄에 알림을 보내도록
설정한다.
**Cycle**이 성공하거나, 다른 **Cycle**이 **점유** 중이어서 종료 코드 0으로 끝나면
이벤트를 쓰지 않는다.

| 키 | 값 |
| --- | --- |
| `result` | 항상 `failed` |
| `action` | `keep`, `deployed`, `issue`, `renew` 중 하나; `reconcile` 단계가 성공하기 전에 실패하면 `unknown` |
| `stage` | 실패한 단계; 아래 표 참고 |
| `rc` | **Cycle**의 종료 코드 |
| `domains` | 공백을 모두 없앤 `CERTWARDEN_DOMAINS`; 값이 비었거나, env 파일이 상속한 값을 바꾸기 전에 실패하면 `unknown` |

| 단계 | 하는 일 |
| --- | --- |
| `config` | `run-cycles`가 **Domain set**의 env 파일을 읽는다 |
| `lock` | **Leader** 잠금을 획득, 확인, 해제한다 |
| `reconcile` | **SSL resource**를 읽고 동작을 정한다. 배포 전용 반영도 여기에 속한다 |
| `acme` | **Certificate**를 발급하거나 갱신한다 |
| `publish` | 발급본을 저장하고 **SSL resource**에 기록한다 |

**Cycle**이 SIGKILL로 끝나면 이벤트가 남지 않는다.

### 발급 실패 진단

acme.sh가 실패하면 Certwarden은 실패 이벤트보다 먼저 stderr에 두 줄을 쓴다.

```text
acme.sh failed with exit code 1
last HTTP response: status 429, content-type application/problem+json, retry-after 3600
```

둘째 줄은 acme.sh가 마지막으로 보낸 HTTP 요청의 응답이다. 응답에 없는 항목은 빼고,
그 요청이 응답을 받지 못했으면 `none`이라고 쓴다. DNS나 검증 단계에서 실패하면
acme.sh가 정리하려고 요청을 더 보낸다. 이때는 마지막 응답이 DNS API의 응답이거나
status 200일 수 있으므로, acme.sh의 메시지나 로그 파일로 원인을 확인한다.

응답 본문을 남기려면 `CERTWARDEN_ACME_LOG_FILE`에 절대 경로를 지정한다. 영속 볼륨
`acme-state`에 있는 `/var/lib/certwarden/acme/acme.log`를 쓴다. 다음 명령으로 로그를
출력한다. 게시 이미지를 쓰는 **Node**에서는 릴리스 오버라이드와
`CERTWARDEN_VERSION`을 추가한다.

```sh
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm --no-deps \
  --entrypoint cat certwarden /var/lib/certwarden/acme/acme.log
```

- acme.sh는 발급할 때마다 요청과 응답을 이 파일에 덧붙인다. 발급에 성공해도
  덧붙인다.
- Certwarden은 파일 권한을 `0600`으로 설정한다.
- acme.sh를 실행하기 전에 파일이 1 MiB보다 크면 Certwarden이 `<경로>.1`로 이름을
  바꾼다. 이전 `<경로>.1`은 덮어쓴다.
- Certwarden이 파일을 준비하지 못하면, 발급이 필요한 **Cycle**은 ACME 서버에
  접속하기 전에 실패한다.

> [!CAUTION]
> 로그에는 계정 URL, nonce, 계정 이메일 같은 민감한 값이 들어갈 수 있다. acme.sh는
> `CF_Token`이 담긴 헤더를 로그에 쓰지 않는다. 그러나 URL과 요청 본문은 로그에
> 쓰며, 일부 다른 DNS 훅은 여기에 자격 증명을 넣는다. 로그를 공유하기 전에 내용을
> 확인한다.

### 설정 키

설정은 환경변수 기반을 유지한다. Docker Compose는 저장소 루트에서
`--env-file .env`로 실행되며 값을 일회성 Certwarden 컨테이너에 전달한다. 키 규칙은
다음과 같다.

- Certwarden 자체 설정은 `CERTWARDEN_` 접두사와 `UPPER_SNAKE_CASE`를 쓴다.
- 서드파티 도구 키는 업스트림 이름을 유지한다: acme.sh의 `CF_Token`과
  `AUTO_UPGRADE`, etcdctl의 `ETCDCTL_*`.
- 테스트 하네스 전용 키는 별도의 `CW_E2E_` 접두사를 쓴다.
- 시크릿은 추적되지 않는 `.env`에만 두고 절대 커밋하지 않는다.

Certwarden 키:

| 키 | 용도 |
| --- | --- |
| `CERTWARDEN_LOCK_BACKEND` | 잠금 플러그인; 현재 `etcd` |
| `CERTWARDEN_DEPLOY_TARGET` | 배포 플러그인; 현재 `apisix` |
| `CERTWARDEN_DOMAINS` | 쉼표로 구분한 **Domain set** 이름 |
| `CERTWARDEN_ACME_ACCOUNT_EMAIL` | ACME 계정 이메일; 발급 또는 갱신 시 필요 |
| `CERTWARDEN_ACME_SERVER` | ACME 디렉터리 URL; 암시적 CA 기본값 없음 |
| `CERTWARDEN_ACME_DNS_HOOK` | acme.sh DNS 훅; 기본값 `dns_cf` |
| `CERTWARDEN_ACME_DNS_SLEEP` | 선택적 acme.sh DNS 전파 대기 시간(초) |
| `CERTWARDEN_ACME_CA_BUNDLE` | 선택적 사설 ACME CA 번들 경로 |
| `CERTWARDEN_ACME_LOG_FILE` | 응답 본문을 담는 선택적 acme.sh 로그의 절대 경로; 비우면 끔 |
| `CERTWARDEN_RENEW_THRESHOLD_DAYS` | 일 단위 **Renewal threshold**; 기본값 `30` |
| `CERTWARDEN_ETCD_ENDPOINTS` | 쉼표로 구분한 etcd 엔드포인트 URL |
| `CERTWARDEN_ETCD_LOCK_KEY` | etcd **Leader** 잠금 키; 기본값 `/locks/certwarden` |
| `CERTWARDEN_APISIX_ADMIN_URL` | APISIX Admin **SSL resource** URL |
| `CERTWARDEN_APISIX_ADMIN_KEY` | APISIX Admin 키; 필수 |
| `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` | APISIX Admin 요청 타임아웃; 기본값 `10` |
| `CERTWARDEN_APISIX_SNIS` | 쉼표로 구분한 SNI; 비우면 **Domain set** 사용 |

#### 접두사 없는 키에서 마이그레이션

접두사 없는 Certwarden 키는 더 이상 읽지 않는다. 기존 `.env` 항목을 아래처럼
`CERTWARDEN_` 이름으로 바꾼다.

| 이전 키 | 현재 키 |
| --- | --- |
| `LOCK_BACKEND` | `CERTWARDEN_LOCK_BACKEND` |
| `DEPLOY_TARGET` | `CERTWARDEN_DEPLOY_TARGET` |
| `DOMAINS` | `CERTWARDEN_DOMAINS` |
| `ACME_ACCOUNT_EMAIL` | `CERTWARDEN_ACME_ACCOUNT_EMAIL` |
| `ACME_SERVER` | `CERTWARDEN_ACME_SERVER` |
| `ACME_DNS_HOOK` | `CERTWARDEN_ACME_DNS_HOOK` |
| `ACME_DNS_SLEEP` | `CERTWARDEN_ACME_DNS_SLEEP` |
| `CA_BUNDLE` | `CERTWARDEN_ACME_CA_BUNDLE` |
| `RENEW_THRESHOLD_DAYS` | `CERTWARDEN_RENEW_THRESHOLD_DAYS` |
| `ETCD_ENDPOINTS` | `CERTWARDEN_ETCD_ENDPOINTS` |
| `ETCD_LOCK_KEY` | `CERTWARDEN_ETCD_LOCK_KEY` |
| `APISIX_ADMIN_URL` | `CERTWARDEN_APISIX_ADMIN_URL` |
| `APISIX_ADMIN_KEY` | `CERTWARDEN_APISIX_ADMIN_KEY` |
| `APISIX_ADMIN_TIMEOUT_SECONDS` | `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` |
| `APISIX_SNIS` | `CERTWARDEN_APISIX_SNIS` |

`CF_Token`, `AUTO_UPGRADE`, `ETCDCTL_*`는 이름을 유지하며 마이그레이션이 필요
없다.

두 **Node**가 서로 다른 **Leader** 잠금을 가지지 않도록 기존 배포를 전환하려면:

1. 모든 **Node**에서 예약된 **Cycle**을 멈추고 진행 중인 **Cycle**이 끝날 때까지
   기다린다.
2. 모든 **Node**를 함께 갱신한다. 위 표대로 모든 키를 바꾸고 모든 **Node**가 같은
   `CERTWARDEN_ETCD_LOCK_KEY` 값을 쓰게 한다. 예를 들어
   `ETCD_LOCK_KEY=/custom/lock`은 `CERTWARDEN_ETCD_LOCK_KEY=/custom/lock`으로
   바뀌어야 한다. 값이 없었다면 비워 두거나 명시적으로 `/locks/certwarden`으로
   둔다. 일부 **Node**는 `/locks/certwarden` 기본값을 쓰고 다른 **Node**는 사용자
   키를 가리키는 상태를 만들지 않는다. 또한 각 **Node**의 예약된 `certwarden`
   명령을 새 Compose 경로와 명시적 env 파일을 쓰도록 바꾼다. 예:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
   ```

   해당 **Node**가 게시 이미지를 쓰면 릴리스 오버라이드와 `CERTWARDEN_VERSION`을
   추가하고, 스케줄을 재개하기 전에 변경된 cron/systemd 명령을 확인한다.
3. Certwarden 이미지를 `.env` 변경과 함께 다시 빌드하고 전환한다.

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
   docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
   ```

   이전 `certwarden:node` 이미지는 새 키를 읽지 못해 잠금을 획득하기 전에
   종료되지만 APISIX는 계속 정상처럼 보일 수 있다.
4. **Node** 하나에서 수동 **Cycle**을 한 번 실행해 종료 코드와 결과가 의도한
   keep/issue/renew 동작과 맞는지 확인한다. 모든 **Node**에서 예약된 **Cycle**을
   재개하기 전에 공유 etcd 잠금과 APISIX **SSL resource**를 확인한다.
5. 롤백하려면 모든 **Node**에서 스케줄을 멈추고 진행 중인 **Cycle**이 끝날 때까지
   기다린 뒤, `docker/apisix/docker-compose.yml`, 이미지, `.env` 키를 함께 되돌린다.
   구/신 Compose 파일, 이미지, 키 이름을 **Node**들 사이에 섞어 쓰지 않는다. 그런
   뒤 수동 **Cycle**을 한 번 실행해 공유 etcd 잠금과 APISIX **SSL resource**를
   확인한 다음 스케줄을 재개한다.

## 릴리스

`main`에서 도달 가능한 `1.2.3` 같은 SemVer 태그(`v` 접두사 없음)를 push하면
`.github/workflows/release.yml`이 트리거된다.

1. `verify` 작업은 태그가 `v` 접두사 없는 `MAJOR.MINOR.PATCH`인지, 태그 커밋이
   `main`의 조상인지 확인하고 게시 전에 `make ci`가 통과하는지 검증한다.
2. `publish` 작업은 Buildx로 `docker/apisix/Dockerfile`을 빌드하고
   `ghcr.io/ppzxc/certwarden`에 정확한 버전 태그와 커밋 SHA 태그로 push한다.
   SBOM, max-level provenance, 레지스트리 attestation을 첨부한다.
3. 작업은 GitHub의 자동 생성 릴리스 노트에 게시된 이미지 태그와 digest를 더해
   GitHub Release를 만든다. 릴리스 실행은 직렬화되며, 이미 GitHub Release가 있는
   태그를 재실행하면 변경 불가능한 버전 태그를 덮어쓰거나 릴리스 생성 오류로
   실패하지 않고 이미지 게시를 건너뛴다.

워크플로는 액션을 커밋 SHA로 고정하고 저장소 `GITHUB_TOKEN`을 사용한다. GHCR에는
별도 레지스트리 자격 증명이 필요 없다. 릴리스 계약은
`tests/release_pipeline.bats`가 다루고, 릴리스 Compose 오버라이드는
`tests/node_template.sh`가 렌더링·검증한다.

## 개발

저장소 루트에서 다음 명령을 실행한다.

| 명령 | 용도 |
| --- | --- |
| `make help` | 사용 가능한 타겟 목록 표시 |
| `make lint` | shellcheck, shfmt, checkbashisms, hadolint 실행 |
| `make test` | 로컬 etcd 통합 테스트를 포함한 셸 테스트와 Bats 테스트 실행 |
| `make test-image` | Docker 이미지 빌드 및 고정된 도구 검증 |
| `make test-e2e` | 단일 Node Pebble, etcd, APISIX E2E 테스트 실행 |
| `make test-e2e-cluster` | 3Node 단일 호스트 클러스터 E2E 테스트 실행(PR 코어) |
| `make test-e2e-cluster-restart` | 클러스터 재시작 매트릭스 실행 |
| `make test-e2e-cluster-nightly` | 전체 nightly/manual 클러스터 매트릭스 실행 |
| `make test-e2e-coverage` | 계층별 E2E 커버리지 리포트 작성 |
| `make ci` | lint, test, image, 두 PR E2E 검사를 순서대로 실행 |
| `make clean` | 다운로드한 테스트 도구를 포함한 `.cache` 제거 |

`make test`는 Docker가 필요 없다. 첫 실행 시 고정된 Bats와 etcd 테스트 의존성을
`.cache`에 내려받는다. lint 도구도 필요할 때 그곳에 내려받는다.

`make test-image`와 E2E 타겟에는 Docker가 필요하다. 이미지나 E2E 검사를 실행하기
전에 서브모듈을 초기화한다.

```sh
git submodule update --init --recursive
```

타겟 없이 `make`를 실행하면 `make help`와 같은 도움말을 보여준다.

### 단계별 E2E 하네스

`make test-e2e`는 단일 Node 여정 전체를 실행하고 스스로 정리한다. 같은 하네스를
한 번에 한 단계씩 구동할 수도 있다.

```sh
sh tests/e2e/run.sh up                  # build and start this run
sh tests/e2e/run.sh doctor               # read-only build/ownership/readiness
sh tests/e2e/run.sh drive initial-issuance
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive deploy-recovery
sh tests/e2e/run.sh collect              # refresh evidence
sh tests/e2e/run.sh down                 # remove only this run's resources
```

`drive`는 `issuance` (`first-issuance`, `initial-issuance`),
`domain-expansion` (`domain-change`), `renewal`, `keep` (`keep-noop`),
`restart-process` (`process-restart`), `recreate-preserve` (`recreate`,
`volume-preserve`), `reinit-volumes` (`reinit`, `volume-reinit`), `recovery`
(`deploy-recovery`), `all`(기본값)을 받는다. `drive all`은 발급, 도메인 확장,
갱신, keep, 프로세스 재시작, 볼륨 보존 재생성, 볼륨 삭제 재초기화, 배포 전용
복구를 의존성 순서대로 실행한다. `drive`는 환경을 정리하지 않는다. `up`과 `down`은
명시적이며 한 번에 하나의 실행만 활성화된다. `recovery`는 Pebble과 challtestsrv를
멈추므로 공유 실행에서는 마지막에 실행한다.

지속성 기능은 실제 재시작 의미를 구분한다.

- `keep`은 갱신 시점이 아닌 임계값, 빈 ACME 설정, 읽기 전용 Admin 키로 실제
  Cycle을 실행한다. ACME 호출, SSL 쓰기, 서빙 fingerprint, 발급본, SSL
  `update_time`, 잠금이 모두 그대로여야 한다.
- `restart-process`는 `docker compose restart`를 사용하고, 컨테이너 ID, 볼륨,
  상태가 keep Cycle을 견뎌야 하며 그 뒤 강제 DNS-01 갱신이 Certificate를
  교체한다.
- `recreate-preserve`는 `docker compose up -d --force-recreate`를 사용한다.
  컨테이너 ID는 바뀌지만 볼륨과 상태는 살아남고, 이어서 강제 갱신이 실행된다.
- `reinit-volumes`는 볼륨을 삭제하고 다음 Cycle이 복구가 아닌 완전한 첫 발급임을
  증명한다.
- `domain-expansion`은 이름 하나짜리 Domain set에 두 번째 이름을 추가하고 하나의
  SSL resource가 SNI 둘을 모두 가짐을 증명한다.

각 실행은 `.e2e-evidence/<run-id>/` 아래에 자체 Compose 프로젝트와 증거 디렉터리를
가진다. 증거에는 Cycle 로그와 종료 코드, 서빙 Certificate와 fingerprint, 발급본
메타데이터, 잠금 상태, doctor 출력, Compose/etcd/APISIX 상태, 지속성 결과,
manifest가 포함된다. 개인키 자료는 가리거나 제거한다. `down`은 증거를 보존하고
`make clean`은 `.cache`만 제거하므로 증거를 지울 수 없다. CI는 보안 기록이 깨끗할
때만 선택된 재스캔 증거 사본을 게시하며, E2E 작업의 성공/실패와 무관하게 게시된
아티팩트를 업로드한다. 테스트 실패 증거도 스캔이 깨끗할 때만 보존한다.

단일 Node 호스트 포트는 실행마다 `CW_E2E_PEBBLE_PORT`,
`CW_E2E_PEBBLE_MGMT_PORT`, `CW_E2E_CHALLTESTSRV_DNS_PORT`,
`CW_E2E_CHALLTESTSRV_HTTP_PORT`, `CW_E2E_ETCD_PORT`,
`CW_E2E_APISIX_ADMIN_PORT`, `CW_E2E_APISIX_SSL_PORT`로 덮어쓸 수 있다. 공개되는
모든 테스트 포트는 루프백 `127.0.0.1`에만 바인딩된다.

### 3Node 클러스터 E2E

`make test-e2e-cluster`는 이미지 하나를 빌드하고, 같은 `/apisix` prefix를 공유하는
etcd 멤버 셋, APISIX 인스턴스 셋, 독립적인 Certwarden 컨텍스트 셋으로 이루어진
테스트 전용 토폴로지를 실행한다. Node A가 Pebble과 challtestsrv를 통해 DNS-01
발급을 수행하고, 테스트는 세 APISIX 서빙 엔드포인트가 같은 Domain set과
Certificate fingerprint를 제시하도록 요구한다. 클러스터 doctor는 etcd
멤버십/quorum과 모든 APISIX를 읽기 전용으로 보고한다.

이것은 **단일 호스트 Docker Compose 시뮬레이션**이며 실제 3호스트 배포, 호스트
네트워킹, 호스트 장애를 증명하지 않는다. `docker/apisix/docker-compose.yml`은
여전히 호스트당 Node 하나인 운영 템플릿이다.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive`는 `contention` (`concurrent-contention`, `concurrent-cycles`), `keep`
(`cluster-keep`), `issuance` (`first-issuance`, `initial-issuance`), `contexts`
(`context-cycles`), `renewal` (`cluster-renewal`), `propagation`
(`three-apisix-propagation`), `domain-expansion` (`domain-change`),
`apisix-failure`, `ca-dns-failure`, `failure-recovery` (두 실패 시나리오),
`etcd-one-member-down`, `etcd-quorum-loss`, `etcd-rolling-restart`,
`etcd-quorum-nightly`, `restart-matrix`, `all`(기본값)을 받는다. PR 경로는
contention, keep, contexts, renewal, propagation, 1멤버 quorum 검사를 실행하며,
quorum 손실, 롤링 재시작, 실패 복구, 재시작 모드, manual 시나리오는
nightly/manual 계층에 남는다. 증거는 `.e2e-evidence/cluster-<run-id>/` 아래에
작성되며 Node별 Cycle 로그와 종료 코드, APISIX별 서빙 Certificate와 fingerprint,
공유 etcd 멤버십/발급본/잠금 메타데이터, 시나리오 역할/결과 기록, doctor 출력,
`simulation: true`를 표시한 manifest를 포함한다. 개인키 자료는 manifest 작성 전에
가리거나 제거한다. `down`은 해당 실행의 Compose 프로젝트만 제거하고 증거는
보존한다.

클러스터 호스트 포트는 `CW_E2E_ETCD1_PORT`, `CW_E2E_ETCD2_PORT`,
`CW_E2E_ETCD3_PORT`, `CW_E2E_APISIX1_ADMIN_PORT`,
`CW_E2E_APISIX2_ADMIN_PORT`, `CW_E2E_APISIX3_ADMIN_PORT`,
`CW_E2E_APISIX1_SSL_PORT`, `CW_E2E_APISIX2_SSL_PORT`,
`CW_E2E_APISIX3_SSL_PORT`, 공유 Pebble/challtestsrv 변수로 덮어쓸 수 있다. 격리된
단일 Node와 클러스터 포트 블록은
[`docs/verification/README.md`](docs/verification/README.md)에 있다.

#### 클러스터 중단 및 복구 시나리오

클러스터 하네스는 중단과 의존성 실패를 위한 nightly/manual 시나리오도 제공한다.
이들은 외부 fault injection(분리된 `docker compose run`, `docker kill`, Compose
라이프사이클 동작, Admin 키, 테스트 전용 Admin 프록시)만 사용해 SIGTERM 잠금
해제, SIGKILL lease 생존, Node 간 배포 전용 복구, 발급본 기록 전 실패,
APISIX 기록 후 수렴, APISIX/CA/DNS 실패 복구, 재시작 모드를 증명하며 중복 발급이나
테스트 전용 제품 훅은 없다.

```sh
sh tests/e2e/cluster/run.sh scenario <name>    # one scenario
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all       # every scenario
```

`scenarios/metadata.json`은 nightly/manual 계층, 타임아웃, 타이밍 민감도를
기록한다. `post-apisix-pre-lock-release`는 타이밍에 민감해 manual이며 예약 실행은
이를 `unverified`로 남긴다. 재시작 매트릭스에는 다섯 모드가 있다:
`cluster-restart-process`, `cluster-recreate-preserve`,
`cluster-restart-simultaneous`, `cluster-restart-ordered`,
`cluster-reinit-volumes`. 시나리오 계약과 증거 배치에 대해서는
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md)와
[`tests/e2e/cluster/scenarios/README.md`](tests/e2e/cluster/scenarios/README.md)를
본다.

### Nightly/manual 매트릭스와 커버리지

통합 `.github/workflows/e2e-nightly.yml`은 스케줄과 `workflow_dispatch`로
실행된다. Bats, 단일 Node E2E, #18-#21 클러스터 실패 매트릭스, #23 재시작
매트릭스, #14 후속 도메인 확장 시나리오를 실행한 뒤 보안 스캔이 깨끗할 때 계층별
증거와 커버리지 리포트를 업로드한다. 예약 실행은 타이밍에 민감한 manual
시나리오를 제외하고 `unverified`로 남기며, `tier=manual` 수동 dispatch는 이를
포함한다. 이것이 유일한 nightly/manual 워크플로다.

로컬 대응 명령:

```sh
make test-e2e-full              # lint, tests, single-Node, cluster nightly/manual, strict coverage
make test-e2e-cluster-nightly   # full #18-#23 cluster matrix; manual included by default
make test-e2e-cluster-restart   # #23 restart matrix only
make test-e2e-coverage          # coverage.json + coverage.md
```

`make test-e2e-full`은 lint, 계약/Bats 스위트, 격리된 포트 블록을 쓰는 단일 Node
일회성 E2E, manual 시나리오를 포함하고 격리된 포트 블록을 쓰는 클러스터 nightly
일회성 E2E, strict 커버리지를 실행한다. `CW_E2E_EVIDENCE_ROOT`를 따르고 그 루트
아래에 Bats와 실행기 결과 파일을 기록하며, 캡처한 실행 디렉터리와 결과 파일을
커버리지에 전달한다. 계층이 실패해도 나머지 계층을 계속 실행해 커버리지 리포트를
작성하고 비정상 종료한다. 이 타겟은 `make ci`에 포함되지 않는다.

`make test-e2e-cluster-nightly`는 덮어쓰지 않는 한
`CW_E2E_NIGHTLY_INCLUDE_MANUAL=1`을 설정한다. 예약 선택을 재현하려면 `0`으로
설정한다. `make test-e2e-coverage`는
`.e2e-evidence/coverage/coverage.json`과 `coverage.md`를 작성한다. 리포트는
Bats, 단일 Node, 단일 호스트 클러스터 시뮬레이션, 실제 3호스트,
Cloudflare/Let's Encrypt 스테이징을 구분한다. 실행되지 않은 항목은 절대 `passed`가
아니라 `unverified`이며, PR과 nightly/manual 계층은 duration과 timeout과 함께
따로 나열된다. 테스트 실패, 최종 정리 manifest 실패, 깨끗하지 않은 개인키 스캔이
있는 계층이나 시나리오는 리포트를 `failed`로 막는다.

`tests/e2e/coverage.sh`에 `--require-executed`를 전달하면 실행 범위를 요구할 수
있다. 옵션은 쉼표로 구분한 `bats`, `single-node`, `cluster-pr`, `cluster-nightly`,
`cluster-manual`을 받는다. 필수 범위가 실패해도 리포트는 명령이 실패하기 전에
작성된다. 필수 범위의 항목 중 하나라도 `unverified` 또는 `failed`이면 실패한다.
옵션이 없으면 리포트는 정보용으로 남고 `unverified` 항목이 명령을 실패시키지
않는다. 차단된 외부 계층은 필수로 요구할 수 없다. nightly 워크플로는 예약 실행과
manual이 아닌 dispatch 실행에서 `bats,single-node,cluster-pr,cluster-nightly`를
요구한다. `tier=manual` dispatch는 `cluster-manual`을 추가하며 예약 실행은 manual
시나리오를 `unverified`로 남긴다.

실제 3호스트와 Cloudflare/Let's Encrypt 스테이징은 차단되거나 수동 게이트로
남아 있으며 절대 `passed`로 보고되지 않는다. 구현된 DNS-01 발급 및 갱신 경로 밖의
ACME 프로토콜 라이프사이클 기능 — 폐기(revocation), 비활성화(deactivation), 계정
키 롤오버, 외부 계정 바인딩, HTTP-01, TLS-ALPN-01, bad nonce 처리, rate limit
처리 — 은 이 검증의 범위 밖이다.

## 검증 스킬과 기능 맵

에이전트의 표준 진입점은
[`.agents/skills/certwarden-verification/SKILL.md`](.agents/skills/certwarden-verification/SKILL.md)다.
저장소 기능 맵, 기능 문서, 커버리지 매트릭스, 증거 규칙은
[`docs/verification/README.md`](docs/verification/README.md)에 있다. 하네스
계약은 [`tests/e2e/README.md`](tests/e2e/README.md)와
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md)에 있다.

스킬과 하네스는 단일 Node와 단일 호스트 클러스터 시뮬레이션 열만 증명한다. 실제
3호스트 배포, 호스트 네트워킹, 호스트 장애, Cloudflare DNS, 공개 DNS 전파,
Let's Encrypt 스테이징은 증명하지 **않는다**. 실제 3호스트 검증은 프로덕션
클러스터 배포 정의가 생길 때까지 차단된 상태이며, Cloudflare와 Let's Encrypt
스테이징은 별도의 수동 게이트로 남는다.
