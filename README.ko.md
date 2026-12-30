# certwarden

[English](README.md) | **한국어**

> 이 문서는 [README.md](README.md)의 한국어 번역이다. 내용이 다르면 영어 원본을 따른다.

Certwarden은 **Node**들 사이에서 인증서를 지키는 도구다. **Domain set** 하나의
**Certificate** 하나를 타겟 서비스 하나에 유지한다. 첫 번째 지원 타겟은 etcd 잠금
백엔드를 사용하는 APISIX 클러스터다. Traefik, Caddy, HAProxy 같은 프록시 타겟도
추가할 계획이다.

각 **Cycle**은 etcd로 **Leader** 역할을 획득하려고 시도한다. **Leader**만 ACME
DNS-01로 **Certificate**를 발급하거나 갱신하고 APISIX **SSL resource**에 기록한다.
Certwarden은 배포하기 전에 발급본을 저장한다. 그래서 나중의 **Cycle**은
**Certificate**를 다시 발급하지 않고 배포 전용으로 복구할 수 있다.

현재 구현하고 검증한 타겟은 `apisix`뿐이다. Docker 자산은 타겟별로 묶여 있다. 그래서
앞으로 추가할 프록시도 각자 이미지와 배포 템플릿을 가질 수 있다.

```text
docker/
  apisix/
    Dockerfile
    docker-compose.yml
    docker-compose.bridge.yml
    docker-compose.release.yml
    certwarden.env.example
```

APISIX `Dockerfile`은 단일 이미지 정의다. `make test-image`, 두 E2E 하네스, 릴리스
워크플로가 이 파일을 사용한다.

릴리스 작업은 `verify`가 통과한 뒤 이 Dockerfile을 다시 빌드한다. 업스트림 베이스
이미지나 APK 패키지가 바뀌면 게시된 digest가 CI에서 테스트한 이미지와 다를 수 있다.
아티팩트가 정확히 같아야 하면 GitHub Release 노트의 digest를 고정한다.

Compose 파일은 역할이 서로 다르다.

- `docker/apisix/docker-compose.yml`은 운영 템플릿이다. 호스트 네트워크에서 호스트당
  **Node** 하나를 실행한다.
- `docker/apisix/docker-compose.release.yml`은 Certwarden 서비스만 덮어쓴다. 그러면
  Certwarden 서비스는 소스를 빌드하지 않고 게시된 이미지를 사용한다.
- `tests/e2e/` 아래의 E2E 하네스는 별도의 일회용 테스트 토폴로지다. 자체 Compose
  파일을 가진다.

## Node 하나 실행하기

아래 명령은 etcd를 사용하는 APISIX 타겟용이다. 저장소 루트에서 실행한다.

1. `docker/apisix/certwarden.env.example`을 추적되지 않는 `.env`로 복사한다.
2. `.env`에 필요한 값을 채운다. 최소한 `CERTWARDEN_APISIX_ADMIN_KEY`를 채운다.
3. **Cycle**이 발급해야 하면 `CERTWARDEN_DOMAINS`, `CF_Token`, ACME 설정도 채운다.

소스를 빌드하지 않고 게시된 릴리스 이미지를 실행하려면 릴리스 버전을 고정한다. 그리고
릴리스 Compose 오버라이드를 사용한다.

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

게시된 이미지는 `ghcr.io/ppzxc/certwarden`에 있다. 릴리스 작업은 정확한 버전 태그와
커밋 SHA 태그만 게시한다. 움직이는 major/latest 별칭은 게시하지 않는다. 태그에 이미
GitHub Release가 있으면 그 태그를 다시 게시하지 않는다. 릴리스 노트와 작업 요약에도
변경 불가능한 digest가 나온다.

GHCR 패키지가 아직 비공개라면 pull하기 전에 인증한다. `read:packages` 권한이 있는
토큰을 사용한다.

```sh
printf '%s' "$GHCR_TOKEN" | docker login ghcr.io -u <github-user> --password-stdin
```

다른 방법으로, 저장소 소유자가 GitHub 패키지 설정에서 패키지를 공개로 바꿀 수 있다.
그러면 운영자는 로그인하지 않고 pull할 수 있다.

위의 `pull`, `up -d`, `run --rm certwarden` 명령은 서비스를 준비하고 **Cycle**을 한
번 실행한다. 갱신이 계속되게 하려면 호스트 cron이나 systemd 타이머에 일회성
**Cycle**을 예약한다. 예:

```sh
17 3 * * * cd /opt/certwarden && CERTWARDEN_VERSION=1.2.3 docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml -f docker/apisix/docker-compose.release.yml \
  run --rm certwarden
```

`up -d`는 `cycle` 프로필을 시작하지 않는다. 예약 명령은 두 Compose 파일과
`CERTWARDEN_VERSION`을 모두 포함해야 한다.

**Cycle**은 각 **Node**에 하루 한 번 예약한다. **Node**마다 다른 시각을 사용한다.
발급이 필요한 **Cycle**은 실패할 때마다 새 주문을 넣을 수 있고, **Node**마다 시도가
더해진다. Let's Encrypt는
[같은 이름 집합의 **Certificate**를 7일에 5장](https://letsencrypt.org/docs/rate-limits/)까지만
발급한다.

로컬 체크아웃에서 빌드하려면 먼저 고정된 서브모듈을 초기화한다. 이미지 빌드에는
서브모듈의 `third_party/acme.sh`가 필요하다. 그다음 이미지를 빌드하고, 서비스를
시작하고, **Cycle**을 한 번 실행한다.

```sh
git submodule update --init --recursive
docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
```

이 **Cycle**도 호스트 cron이나 systemd 타이머에 예약한다. 예:

```sh
17 3 * * * cd /opt/certwarden && docker compose --env-file .env \
  -f docker/apisix/docker-compose.yml run --rm certwarden
```

코드나 설정 키를 바꾼 뒤에는
`docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden`을
다시 실행해야 한다. 그래야 `certwarden:node` 이미지가 호스트의 현재 `.env`와 맞는다.

`cycle` Compose 프로필은 일회성 Certwarden 서비스를 `up -d`에서 제외한다. 각
**Node**에는 자체 호스트, etcd 멤버십, APISIX 인스턴스가 필요하다. 설정 참고는
`docker/apisix/certwarden.env.example`을 본다.

### 브릿지 네트워크 APISIX와 다중 Domain set HA

애플리케이션 서비스가 외부 Docker `backend` 브릿지 네트워크에 격리되어 있으면 브릿지
오버라이드를 사용한다. 외부 `frontend` 네트워크도 있어야 한다. `docker-compose.yml`
위에 `docker/apisix/docker-compose.bridge.yml`을 적용한다.
`docker-compose.release.yml`도 함께 적용할 수 있다.

브릿지 오버라이드는 다음과 같이 동작한다.

- APISIX가 `frontend`와 `backend` 네트워크에 참여한다.
- APISIX가 Admin API를 `127.0.0.1:9180`에만 공개한다.
- `etcd`가 클라이언트 포트를 호스트의 `0.0.0.0:2379`에 바인딩한다. APISIX는
  `host.docker.internal:2379`로 `etcd`에 접속한다.
- `allow_admin`이 RFC1918 브릿지 게이트웨이 CIDR을 허용한다.
  `admin_key_required: true`는 그대로 유지한다.

브릿지 네트워크의 신뢰할 수 없는 컨테이너로부터 `CERTWARDEN_APISIX_ADMIN_KEY`를
보호한다. 호스트 방화벽에서 `2379`와 `2380` 포트를 클러스터 **Node**로만 제한한다.

모든 **Node**에서 독립된 **Domain set** 여러 개를 HA로 관리하려면:

1. **SSL resource**마다 `*.env` 파일 하나를 한 디렉터리에 둔다.
2. 각 파일에 서로 다른 `CERTWARDEN_DOMAINS`, `CERTWARDEN_ETCD_LOCK_KEY`,
   `CERTWARDEN_APISIX_ADMIN_URL`을 지정한다.
3. 디렉터리를 마운트하고 `certwarden run-cycles <domain-sets-dir>`를 실행한다.

Certwarden은 각 `.env`를 `set -aeu`를 켠 격리된 자식 셸(`run-cycle`)에서 실행한다.
`INT`나 `TERM`을 받으면 활성 자식에 `TERM`을 보내고 자식이 끝날 때까지 기다린다.
블로킹 훅도 중단해야 하면 호출자가 프로세스 그룹을 종료하는 것이 좋다.

> [!CAUTION]
> 스테이징 검증은 서빙하지 않는 별도의 테스트 **SSL resource**와 테스트 잠금 키로만
> 실행한다. 만료 판단은 서빙 중인 **Certificate**의 `notAfter`만 검사한다(ADR-0006).
> `CERTWARDEN_ACME_SERVER`를 스테이징에서 프로덕션으로 바꾸어도 Certwarden은 90일
> 스테이징 **Certificate**를 **Renewal threshold**까지 유지한다.
>
> 다음 규칙도 지킨다.
>
> - 검증이 끝나면 스테이징 테스트 리소스를 삭제한다.
> - 다른 프록시에서 전환하면 먼저 유효한 프로덕션 **Certificate**를 라이브 **SSL
>   resource**에 넣는다.
> - 모든 **Node**가 전환 검사를 통과한 뒤에만 라이브 **SSL resource**에 프로덕션
>   `CERTWARDEN_ACME_SERVER`를 설정한다.

### 실패 이벤트

**Cycle**이 실패하면 Certwarden은 stderr에 다음 형식으로 정확히 한 줄을 쓴다.

```text
CERTWARDEN_EVENT result=failed action=renew stage=acme rc=2 domains=example.com,*.example.com
```

`CERTWARDEN_EVENT result=failed`로 시작하는 줄이 나오면 알림을 보내도록 로그 수집기를
설정한다. **Cycle**이 성공하면 이벤트를 쓰지 않는다. 다른 **Cycle**이 이미
**Leader** 잠금을 **점유**해서 종료 코드 0으로 끝날 때도 이벤트를 쓰지 않는다.

| 키 | 값 |
| --- | --- |
| `result` | 항상 `failed` |
| `action` | `keep`, `deployed`, `issue`, `renew` 중 하나. `reconcile` 단계가 성공하기 전에 **Cycle**이 실패하면 `unknown`이다 |
| `stage` | 실패한 단계. 다음 표를 참고한다 |
| `rc` | **Cycle**의 종료 코드 |
| `domains` | 공백을 모두 없앤 `CERTWARDEN_DOMAINS`. `CERTWARDEN_DOMAINS`가 비었으면 `unknown`이다. env 파일이 상속한 값을 바꾸기 전에 실패해도 `unknown`이다 |

| 단계 | 하는 일 |
| --- | --- |
| `config` | `run-cycles`가 **Domain set**의 env 파일을 읽는다 |
| `lock` | **Leader** 잠금을 획득, 확인, 해제한다 |
| `reconcile` | **SSL resource**를 읽고 동작을 정한다. 배포 전용 반영도 이 단계에 속한다 |
| `acme` | **Certificate**를 발급하거나 갱신한다 |
| `publish` | 발급본을 저장하고 **SSL resource**에 기록한다 |

SIGKILL이 **Cycle**을 끝내면 이벤트가 남지 않는다.

### 발급 실패 진단

acme.sh가 실패하면 Certwarden은 실패 이벤트보다 먼저 stderr에 두 줄을 쓴다.

```text
acme.sh failed with exit code 1
last HTTP response: status 429, content-type application/problem+json, retry-after 3600
```

둘째 줄은 acme.sh가 마지막으로 보낸 HTTP 요청의 응답을 설명한다. 응답에 없는 항목은
생략한다. 마지막 요청이 응답을 받지 못했으면 `none`이라고 쓴다.

DNS나 검증 단계에서 실패하면 acme.sh는 정리하려고 요청을 더 보낸다. 이때 마지막 응답은
DNS API의 응답이거나 status 200일 수 있다. 이런 실패는 acme.sh의 메시지나 로그 파일로
확인한다.

응답 본문을 남기려면 `CERTWARDEN_ACME_LOG_FILE`에 절대 경로를 지정한다. 영속 볼륨
`acme-state`에 있는 `/var/lib/certwarden/acme/acme.log`를 사용한다. 아래 명령은
로그를 출력한다. **Node**가 게시된 이미지를 사용하면 릴리스 오버라이드와
`CERTWARDEN_VERSION`을 추가한다.

```sh
docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm --no-deps \
  --entrypoint cat certwarden /var/lib/certwarden/acme/acme.log
```

- acme.sh는 발급할 때마다 요청과 응답을 이 파일에 덧붙인다. 발급에 성공해도
  덧붙인다.
- Certwarden은 파일 권한을 `0600`으로 설정한다.
- acme.sh를 실행하기 전에 파일이 1 MiB보다 크면 Certwarden이 파일 이름을
  `<경로>.1`로 바꾼다. 이전 `<경로>.1`은 덮어쓴다.
- Certwarden이 파일을 준비하지 못하면, 발급이 필요한 **Cycle**은 ACME 서버에
  접속하기 전에 실패한다.

> [!CAUTION]
> 로그를 공유하기 전에 내용을 확인한다. 로그에는 계정 URL, nonce, 계정 이메일 같은
> 민감한 값이 들어갈 수 있다. acme.sh는 `CF_Token`이 담긴 헤더를 로그에 쓰지 않는다.
> 그러나 URL과 요청 본문은 로그에 쓴다. 일부 다른 DNS 훅은 URL이나 요청 본문에 자격
> 증명을 넣는다.

### 설정 키

Certwarden은 환경 변수에서 설정을 읽는다. 저장소 루트에서 Docker Compose를
`--env-file .env`로 실행한다. Docker Compose가 값을 일회성 Certwarden 컨테이너에
전달한다. 키 규칙은 다음과 같다.

- Certwarden 자체 설정은 `CERTWARDEN_` 접두사와 `UPPER_SNAKE_CASE`를 사용한다.
- 서드파티 도구 키는 업스트림 이름을 유지한다. acme.sh의 `CF_Token`과
  `AUTO_UPGRADE`, etcdctl의 `ETCDCTL_*`가 여기에 속한다.
- 테스트 하네스만 사용하는 키는 별도의 `CW_E2E_` 접두사를 사용한다.
- 시크릿은 추적되지 않는 `.env`에만 둔다. 절대 커밋하지 않는다.

Certwarden 키:

| 키 | 용도 |
| --- | --- |
| `CERTWARDEN_LOCK_BACKEND` | 잠금 플러그인(현재 `etcd`) |
| `CERTWARDEN_DEPLOY_TARGET` | 배포 플러그인(현재 `apisix`) |
| `CERTWARDEN_DOMAINS` | 쉼표로 구분한 **Domain set** 이름 |
| `CERTWARDEN_ACME_ACCOUNT_EMAIL` | ACME 계정 이메일. 발급하거나 갱신할 때 필요하다 |
| `CERTWARDEN_ACME_SERVER` | ACME 디렉터리 URL. 암시적 CA 기본값은 없다 |
| `CERTWARDEN_ACME_DNS_HOOK` | acme.sh DNS 훅. 기본값은 `dns_cf`다 |
| `CERTWARDEN_ACME_DNS_SLEEP` | acme.sh의 DNS 전파 대기 시간(초). 선택 항목이다 |
| `CERTWARDEN_ACME_CA_BUNDLE` | 사설 ACME CA 번들 경로. 선택 항목이다 |
| `CERTWARDEN_ACME_LOG_FILE` | 응답 본문을 담는 acme.sh 로그의 절대 경로. 선택 항목이다. 비우면 로그를 끈다 |
| `CERTWARDEN_RENEW_THRESHOLD_DAYS` | 일 단위 **Renewal threshold**. 기본값은 `30`이다 |
| `CERTWARDEN_ETCD_ENDPOINTS` | 쉼표로 구분한 etcd 엔드포인트 URL |
| `CERTWARDEN_ETCD_LOCK_KEY` | etcd **Leader** 잠금 키. 기본값은 `/locks/certwarden`이다 |
| `CERTWARDEN_APISIX_ADMIN_URL` | APISIX Admin **SSL resource** URL |
| `CERTWARDEN_APISIX_ADMIN_KEY` | APISIX Admin 키. 필수 항목이다 |
| `CERTWARDEN_APISIX_ADMIN_TIMEOUT_SECONDS` | APISIX Admin 요청 타임아웃. 기본값은 `10`이다 |
| `CERTWARDEN_APISIX_SNIS` | 쉼표로 구분한 SNI. 비우면 **Domain set**을 사용한다 |

#### 접두사 없는 키에서 마이그레이션

Certwarden은 접두사 없는 키를 더 이상 읽지 않는다. 기존 `.env` 항목을 `CERTWARDEN_`
이름으로 바꾼다.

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

`CF_Token`, `AUTO_UPGRADE`, `ETCDCTL_*`는 이름을 유지한다. 이 키들은 마이그레이션하지
않아도 된다.

마이그레이션하는 동안 두 **Node**가 서로 다른 **Leader** 잠금을 가지면 안 된다. 기존
배포를 전환하려면:

1. 모든 **Node**에서 예약된 **Cycle**을 멈춘다. 진행 중인 **Cycle**이 끝날 때까지
   기다린다.
2. 모든 **Node**를 함께 갱신한다.

   - 위 표대로 모든 키의 이름을 바꾼다.
   - 모든 **Node**가 같은 `CERTWARDEN_ETCD_LOCK_KEY` 값을 사용하게 한다. 예를 들어
     `ETCD_LOCK_KEY=/custom/lock`은 `CERTWARDEN_ETCD_LOCK_KEY=/custom/lock`으로
     바뀌어야 한다.
   - 이전 키에 값이 없었다면 현재 키를 비워 두거나 `/locks/certwarden`으로 설정한다.
   - 일부 **Node**는 기본값 `/locks/certwarden`을 사용하고 다른 **Node**는 사용자 지정
     키를 가리키는 상태를 만들지 않는다.

   각 **Node**의 예약된 `certwarden` 명령도 바꾼다. 새 Compose 경로와 명시적 env
   파일을 사용한다. 예:

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml run --rm certwarden
   ```

   **Node**가 게시된 이미지를 사용하면 릴리스 오버라이드와 `CERTWARDEN_VERSION`을
   추가한다. 예약을 재개하기 전에 바뀐 cron 또는 systemd 명령을 확인한다.
3. Certwarden 이미지를 다시 빌드하고 `.env` 변경과 함께 전환한다.

   ```sh
   docker compose --env-file .env -f docker/apisix/docker-compose.yml build certwarden
   docker compose --env-file .env -f docker/apisix/docker-compose.yml up -d
   ```

   이전 `certwarden:node` 이미지는 새 키를 읽지 않는다. 이전 이미지는 잠금을 획득하기
   전에 종료한다. 그래도 APISIX는 계속 정상처럼 보일 수 있다.
4. **Node** 하나에서 수동 **Cycle**을 한 번 실행한다. 종료 코드와 결과가 의도한
   keep/issue/renew 동작과 맞는지 확인한다.
5. 공유 etcd 잠금과 APISIX **SSL resource**를 확인한다. 그다음 모든 **Node**에서
   예약된 **Cycle**을 재개한다.

롤백하려면:

1. 모든 **Node**에서 예약을 멈춘다. 진행 중인 **Cycle**이 끝날 때까지 기다린다.
2. `docker/apisix/docker-compose.yml`, 이미지, `.env` 키를 함께 되돌린다. 이전과 새
   Compose 파일, 이미지, 키 이름을 **Node**들 사이에 섞지 않는다.
3. 수동 **Cycle**을 한 번 실행한다.
4. 공유 etcd 잠금과 APISIX **SSL resource**를 확인한다. 그다음 예약을 재개한다.

## 릴리스

`1.2.3` 같은 SemVer 태그를 push하면 `.github/workflows/release.yml`이 시작한다.
태그에는 `v` 접두사가 없어야 한다. 태그는 `main`에서 도달할 수 있어야 한다.

1. `verify` 작업은 태그가 `v` 접두사 없는 `MAJOR.MINOR.PATCH`인지 확인한다. 태그
   커밋이 `main`의 조상인지도 확인한다. 워크플로가 게시하기 전에 `make ci`도 통과해야
   한다.
2. `publish` 작업은 Buildx로 `docker/apisix/Dockerfile`을 빌드한다.
   `ghcr.io/ppzxc/certwarden`에 정확한 버전 태그와 커밋 SHA 태그로 push한다. SBOM,
   max-level provenance, 레지스트리 attestation을 첨부한다.
3. `publish` 작업은 GitHub Release를 만든다. 릴리스에는 GitHub가 생성한 노트, 게시된
   이미지 태그, digest가 들어간다.

릴리스는 한 번에 하나씩 차례로 실행된다. 태그에 이미 GitHub Release가 있으면 재실행은
이미지 게시를 건너뛴다. 재실행은 변경 불가능한 버전을 덮어쓰지 않는다. 릴리스 생성
단계에서 실패하지도 않는다.

워크플로는 액션을 커밋 SHA로 고정하고 저장소 `GITHUB_TOKEN`을 사용한다. GHCR에는 별도
레지스트리 자격 증명이 필요 없다. `tests/release_pipeline.bats`가 릴리스 계약을 다룬다.
`tests/node_template.sh`는 릴리스 Compose 오버라이드를 렌더링하고 검증한다.

## 개발

저장소 루트에서 다음 명령을 실행한다.

| 명령 | 용도 |
| --- | --- |
| `make help` | 사용할 수 있는 타겟을 보여준다 |
| `make lint` | shellcheck, shfmt, checkbashisms, hadolint를 실행한다 |
| `make test` | 셸 테스트와 Bats 테스트를 실행한다. 로컬 etcd 통합 테스트도 포함한다 |
| `make test-image` | Docker 이미지를 빌드하고 고정된 도구를 검증한다 |
| `make test-e2e` | Pebble, etcd, APISIX로 단일 Node E2E 테스트를 실행한다 |
| `make test-e2e-cluster` | 단일 호스트에서 3Node 클러스터 E2E 테스트를 실행한다(PR 코어) |
| `make test-e2e-cluster-restart` | 클러스터 재시작 매트릭스를 실행한다 |
| `make test-e2e-cluster-nightly` | 전체 nightly/manual 클러스터 매트릭스를 실행한다 |
| `make test-e2e-coverage` | 계층별 E2E 커버리지 리포트를 작성한다 |
| `make ci` | lint, test, image, 두 PR E2E 검사를 순서대로 실행한다 |
| `make clean` | `.cache`와 그 안의 내려받은 테스트 도구를 제거한다 |

`make test`에는 Docker가 필요 없다. 처음 실행할 때 고정된 Bats와 etcd 테스트 의존성을
`.cache`에 내려받는다. lint 도구도 필요할 때 `.cache`에 내려받는다.

`make test-image`와 E2E 타겟에는 Docker가 필요하다. 이미지나 E2E 검사를 실행하기 전에
서브모듈을 초기화한다.

```sh
git submodule update --init --recursive
```

타겟 없이 `make`를 실행하면 `make help`와 같은 도움말이 나온다.

### 단계별 E2E 하네스

`make test-e2e`는 단일 Node 여정 전체를 실행한 뒤 자기 리소스를 제거한다. 같은
하네스를 한 번에 한 단계씩 실행할 수도 있다.

```sh
sh tests/e2e/run.sh up                  # build and start this run
sh tests/e2e/run.sh doctor               # read-only build/ownership/readiness
sh tests/e2e/run.sh drive initial-issuance
sh tests/e2e/run.sh drive renewal
sh tests/e2e/run.sh drive deploy-recovery
sh tests/e2e/run.sh collect              # refresh evidence
sh tests/e2e/run.sh down                 # remove only this run's resources
```

`drive`는 다음 기능을 받는다. `drive all`은 표의 순서대로 실행한다. 표의 순서는 의존성
순서다.

| 기능 | 별칭 | 하는 일 |
| --- | --- | --- |
| `issuance` | `first-issuance`, `initial-issuance` | 발급 |
| `domain-expansion` | `domain-change` | 도메인 확장 |
| `renewal` | 없음 | 갱신 |
| `keep` | `keep-noop` | 유지 |
| `restart-process` | `process-restart` | 프로세스 재시작 |
| `recreate-preserve` | `recreate`, `volume-preserve` | 볼륨을 보존하는 재생성 |
| `reinit-volumes` | `reinit`, `volume-reinit` | 볼륨을 삭제하는 재초기화 |
| `recovery` | `deploy-recovery` | 배포 전용 복구 |
| `all` | 없음 | 위의 모든 기능. 기본값이다 |

`drive`는 환경을 절대 제거하지 않는다. `up`과 `down`은 명시적으로 실행한다. 한 번에 한
실행만 활성 상태가 된다. 공유 실행에서는 `recovery`를 마지막에 실행한다. `recovery`는
Pebble과 challtestsrv를 멈추기 때문이다.

지속성 기능은 실제 재시작 의미를 구분한다.

- `keep`은 갱신 시점이 아닌 임계값, 빈 ACME 설정, 읽기 전용 Admin 키로 실제 Cycle을
  실행한다. ACME를 호출하거나 SSL resource에 기록하면 안 된다. 서빙 fingerprint,
  발급본, SSL `update_time`, 잠금은 바뀌면 안 된다.
- `restart-process`는 `docker compose restart`를 사용한다. 컨테이너 ID, 볼륨, 상태는
  keep Cycle이 끝나도 그대로 남아야 한다. 그 뒤 강제 DNS-01 갱신이 Certificate를
  교체한다.
- `recreate-preserve`는 `docker compose up -d --force-recreate`를 사용한다. 컨테이너
  ID는 바뀌지만 볼륨과 상태는 남는다. 그 뒤 강제 갱신을 실행한다.
- `reinit-volumes`는 볼륨을 삭제한다. 다음 Cycle이 복구가 아니라 완전히 새로운 첫
  발급임을 증명한다.
- `domain-expansion`은 이름이 하나인 Domain set에 두 번째 이름을 추가한다. SSL
  resource 하나가 두 SNI를 모두 가짐을 증명한다.

각 실행은 자체 Compose 프로젝트와 `.e2e-evidence/<run-id>/` 아래의 증거 디렉터리를
가진다. 증거는 다음 항목을 포함한다.

- Cycle 로그와 종료 코드
- 서빙 Certificate와 fingerprint
- 발급본 메타데이터
- 잠금 상태
- doctor 출력
- Compose, etcd, APISIX 상태
- 지속성 결과
- manifest

하네스는 개인키 자료를 가리거나 제거한다. `down`은 증거를 보존한다. `make clean`은
`.cache`만 제거하므로 증거를 지울 수 없다.

CI는 증거를 선택하고 그 사본을 다시 스캔한다. 보안 기록이 깨끗할 때만 사본을 게시한다.
CI는 E2E 작업이 성공하든 실패하든 게시된 아티팩트를 업로드한다. 테스트 실패 증거도
스캔이 깨끗할 때만 보존한다.

다음 변수로 실행마다 단일 Node 호스트 포트를 덮어쓸 수 있다.

- `CW_E2E_PEBBLE_PORT`
- `CW_E2E_PEBBLE_MGMT_PORT`
- `CW_E2E_CHALLTESTSRV_DNS_PORT`
- `CW_E2E_CHALLTESTSRV_HTTP_PORT`
- `CW_E2E_ETCD_PORT`
- `CW_E2E_APISIX_ADMIN_PORT`
- `CW_E2E_APISIX_SSL_PORT`

공개하는 모든 테스트 포트는 루프백 `127.0.0.1`에 바인딩한다.

### 3Node 클러스터 E2E

`make test-e2e-cluster`는 이미지 하나를 빌드하고 테스트 전용 토폴로지를 실행한다.
토폴로지는 다음과 같이 구성한다.

- etcd 멤버 셋
- 같은 `/apisix` prefix를 공유하는 APISIX 인스턴스 셋
- 독립된 Certwarden 컨텍스트 셋

Node A는 Pebble과 challtestsrv를 사용해 DNS-01로 Certificate를 발급한다. 그다음
테스트는 세 APISIX 서빙 엔드포인트가 모두 같은 Domain set과 Certificate fingerprint를
제시하도록 요구한다. 클러스터 doctor는 etcd 멤버십, etcd quorum, 모든 APISIX를
보고한다. doctor는 읽기 전용이다.

이 토폴로지는 **단일 호스트 Docker Compose 시뮬레이션**이다. 실제 3호스트 배포, 호스트
네트워킹, 호스트 장애를 증명하지 않는다. `docker/apisix/docker-compose.yml`은 여전히
호스트당 Node 하나인 운영 템플릿이다.

```sh
sh tests/e2e/cluster/run.sh up
sh tests/e2e/cluster/run.sh doctor
sh tests/e2e/cluster/run.sh drive all
sh tests/e2e/cluster/run.sh collect
sh tests/e2e/cluster/run.sh down
```

`drive`는 다음 기능을 받는다.

| 기능 | 별칭 |
| --- | --- |
| `contention` | `concurrent-contention`, `concurrent-cycles` |
| `keep` | `cluster-keep` |
| `issuance` | `first-issuance`, `initial-issuance` |
| `contexts` | `context-cycles` |
| `renewal` | `cluster-renewal` |
| `propagation` | `three-apisix-propagation` |
| `domain-expansion` | `domain-change` |
| `apisix-failure` | 없음 |
| `ca-dns-failure` | 없음 |
| `failure-recovery` | 없음. 두 실패 시나리오를 실행한다 |
| `etcd-one-member-down` | 없음 |
| `etcd-quorum-loss` | 없음 |
| `etcd-rolling-restart` | 없음 |
| `etcd-quorum-nightly` | 없음 |
| `restart-matrix` | 없음 |
| `all` | 없음. 기본값이다 |

PR 경로는 contention, keep, contexts, renewal, propagation, 1멤버 quorum 검사를
실행한다. quorum 손실, 롤링 재시작, 실패 복구, 재시작 모드, manual 시나리오는
nightly/manual 계층에 남는다.

하네스는 `.e2e-evidence/cluster-<run-id>/` 아래에 증거를 쓴다. 증거는 다음 항목을
포함한다.

- Node별 Cycle 로그와 종료 코드
- APISIX별 서빙 Certificate와 fingerprint
- 공유 etcd 멤버십, 발급본, 잠금 메타데이터
- 시나리오 역할과 결과 기록
- doctor 출력
- `simulation: true`를 표시한 manifest

하네스는 manifest를 쓰기 전에 개인키 자료를 가리거나 제거한다. `down`은 자기 실행의
Compose 프로젝트만 제거하고 증거를 보존한다.

다음 변수로 클러스터 호스트 포트를 덮어쓸 수 있다.

- `CW_E2E_ETCD1_PORT`, `CW_E2E_ETCD2_PORT`, `CW_E2E_ETCD3_PORT`
- `CW_E2E_APISIX1_ADMIN_PORT`, `CW_E2E_APISIX2_ADMIN_PORT`,
  `CW_E2E_APISIX3_ADMIN_PORT`
- `CW_E2E_APISIX1_SSL_PORT`, `CW_E2E_APISIX2_SSL_PORT`,
  `CW_E2E_APISIX3_SSL_PORT`
- 공유 Pebble과 challtestsrv 변수

격리된 단일 Node와 클러스터 포트 블록은
[`docs/verification/README.md`](docs/verification/README.md)에 있다.

#### 클러스터 중단 및 복구 시나리오

클러스터 하네스는 중단과 의존성 실패를 다루는 nightly/manual 시나리오도 제공한다.
시나리오는 외부 fault injection만 사용한다.

- 분리된 `docker compose run`
- `docker kill`
- Compose 라이프사이클 동작
- Admin 키
- 테스트 전용 Admin 프록시

시나리오는 중복 발급이나 테스트 전용 제품 훅 없이 다음 동작을 증명한다.

- SIGTERM을 받았을 때의 잠금 해제
- SIGKILL 뒤의 lease 생존
- Node 간 배포 전용 복구
- 발급본 기록 전의 실패
- APISIX 기록 후의 수렴
- APISIX, CA, DNS 실패의 복구
- 재시작 모드

```sh
sh tests/e2e/cluster/run.sh scenario <name>    # one scenario
sh tests/e2e/cluster/run.sh scenario nightly   # non-manual scenarios only
sh tests/e2e/cluster/run.sh scenario manual    # manual scenarios only
sh tests/e2e/cluster/run.sh scenario all       # every scenario
```

`scenarios/metadata.json`은 nightly/manual 계층, 타임아웃, 타이밍 민감도를 기록한다.
`post-apisix-pre-lock-release`는 타이밍에 민감하므로 manual이다. 예약 실행은 이
시나리오를 `unverified`로 남긴다.

재시작 매트릭스에는 다섯 모드가 있다.

- `cluster-restart-process`
- `cluster-recreate-preserve`
- `cluster-restart-simultaneous`
- `cluster-restart-ordered`
- `cluster-reinit-volumes`

시나리오 계약과 증거 배치는
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md)와
[`tests/e2e/cluster/scenarios/README.md`](tests/e2e/cluster/scenarios/README.md)를
본다.

### Nightly/manual 매트릭스와 커버리지

통합 `.github/workflows/e2e-nightly.yml`은 예약 일정과 `workflow_dispatch`로 실행된다.
이 파일이 유일한 nightly/manual 워크플로다. 다음 검사를 실행한다.

- Bats
- 단일 Node E2E
- #18-#21 클러스터 실패 매트릭스
- #23 재시작 매트릭스
- #14 후속 도메인 확장 시나리오

그다음 워크플로는 보안 스캔이 깨끗할 때 계층별 증거와 커버리지 리포트를 업로드한다.
예약 실행은 타이밍에 민감한 manual 시나리오를 제외하고 `unverified`로 남긴다.
`tier=manual` 수동 dispatch는 manual 시나리오를 포함한다.

로컬 대응 명령:

```sh
make test-e2e-full              # lint, tests, single-Node, cluster nightly/manual, strict coverage
make test-e2e-cluster-nightly   # full #18-#23 cluster matrix; manual included by default
make test-e2e-cluster-restart   # #23 restart matrix only
make test-e2e-coverage          # coverage.json + coverage.md
```

`make test-e2e-full`은 다음 계층을 실행한다.

- lint
- 계약/Bats 스위트
- 격리된 포트 블록을 쓰는 단일 Node 일회성 E2E
- manual 시나리오를 포함하고 격리된 포트 블록을 쓰는 클러스터 nightly 일회성 E2E
- strict 커버리지

이 타겟은 `CW_E2E_EVIDENCE_ROOT`를 따르고 그 루트 아래에 Bats와 실행기 결과 파일을
기록한다. 캡처한 실행 디렉터리와 결과 파일은 커버리지에 전달한다. 계층이 실패해도
나머지 계층을 계속 실행하고 커버리지 리포트를 작성한다. 그다음 0이 아닌 종료 코드로
끝난다. 이 타겟은 `make ci`에 속하지 않는다.

`make test-e2e-cluster-nightly`는 사용자가 덮어쓰지 않으면
`CW_E2E_NIGHTLY_INCLUDE_MANUAL=1`을 설정한다. 예약 실행과 같은 선택을 재현하려면 `0`으로
설정한다.

`make test-e2e-coverage`는 `.e2e-evidence/coverage/coverage.json`과 `coverage.md`를
작성한다. 리포트는 다음 그룹을 구분한다.

- Bats
- 단일 Node
- 단일 호스트 클러스터 시뮬레이션
- 실제 3호스트
- Cloudflare/Let's Encrypt 스테이징

실행하지 않은 항목은 절대 `passed`가 아니라 `unverified`다. 리포트는 PR 계층과
nightly/manual 계층을 duration, timeout과 함께 따로 보여준다. 계층이나 시나리오에 다음
문제가 하나라도 있으면 리포트는 `failed`가 된다.

- 실패한 테스트
- 실패한 최종 정리 manifest
- 깨끗하지 않은 개인키 스캔

실행 범위를 요구하려면 `tests/e2e/coverage.sh`에 `--require-executed`를 전달한다. 이
옵션은 쉼표로 구분한 `bats`, `single-node`, `cluster-pr`, `cluster-nightly`,
`cluster-manual`을 받는다.

필수 범위의 항목 중 하나라도 `unverified` 또는 `failed`이면 그 범위는 실패한다. 명령은
필수 범위 때문에 실패하기 전에 리포트를 작성한다. 옵션이 없으면 리포트는 정보용으로
남고 `unverified` 항목은 명령을 실패시키지 않는다. 차단된 외부 계층은 요구할 수 없다.

예약 실행과 manual이 아닌 dispatch 실행에서 nightly 워크플로는
`bats,single-node,cluster-pr,cluster-nightly`를 요구한다. `tier=manual` dispatch는
`cluster-manual`을 추가한다. 예약 실행은 manual 시나리오를 `unverified`로 남긴다.

실제 3호스트와 Cloudflare/Let's Encrypt 스테이징은 차단된 게이트나 수동 게이트로
남는다. 리포트는 이 게이트를 절대 `passed`로 보고하지 않는다.

ACME 프로토콜 라이프사이클 기능 중 구현된 DNS-01 발급과 갱신 경로를 벗어나는 기능은
이 검증의 범위 밖이다. 예:

- 폐기(revocation)
- 비활성화(deactivation)
- 계정 키 롤오버
- 외부 계정 바인딩
- HTTP-01
- TLS-ALPN-01
- bad nonce 처리
- rate limit 처리

## 검증 스킬과 기능 맵

에이전트의 표준 진입점은
[`.agents/skills/certwarden-verification/SKILL.md`](.agents/skills/certwarden-verification/SKILL.md)다.
저장소 기능 맵, 기능 문서, 커버리지 매트릭스, 증거 규칙은
[`docs/verification/README.md`](docs/verification/README.md)에 있다. 하네스 계약은
[`tests/e2e/README.md`](tests/e2e/README.md)와
[`tests/e2e/cluster/README.md`](tests/e2e/cluster/README.md)에 있다.

스킬과 하네스는 단일 Node와 단일 호스트 클러스터 시뮬레이션 열만 증명한다. 다음 항목은
증명하지 **않는다**.

- 실제 3호스트 배포
- 호스트 네트워킹
- 호스트 장애
- Cloudflare DNS
- 공개 DNS 전파
- Let's Encrypt 스테이징

실제 3호스트 검증은 프로덕션 클러스터 배포 정의가 생길 때까지 차단된 상태로 남는다.
Cloudflare와 Let's Encrypt 스테이징은 별도의 수동 게이트로 남는다.
