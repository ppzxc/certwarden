---
status: "accepted"
date: 2026-12-14
decision-makers: ppzxc
---

# 서빙 중인 Certificate의 notAfter로 갱신을 판단한다

## Context and Problem Statement

0002는 **SSL resource**의 `validity_end`를 갱신 기준으로 정했다. 그러나 APISIX 3.7에서 이 필드는 스키마에서 제거됐고, 3.6에서도 APISIX가 **Certificate**에서 자동 계산하는 값이 아니라 클라이언트가 쓴 값을 돌려주는 필드였다. Certwarden은 이 필드를 쓰지 않으므로 실제 APISIX 3.7 이상에서는 갱신 판단이 성립하지 않는다. 서빙 중인 **Certificate**의 만료를 어디서 읽을 것인가?

## Decision Drivers

* 실제로 서빙 중인 **Certificate**를 기준으로 한다.
* 현재 APISIX에서도 같은 판단이 성립한다.
* **Leader**가 바뀌어도 판단이 바뀌지 않는다.
* Admin API 장애가 새 발급으로 이어지지 않는다.

## Considered Options

* **SSL resource**의 `value.cert`에 있는 **Certificate**의 `notAfter` 사용
* APISIX 3.6에 고정하고 Certwarden이 `validity_end`를 계산해 PUT에 포함
* 발급 도구의 로컬 파일 만료 사용
* 조회 실패를 만료로 간주

## Decision Outcome

Chosen option: "**SSL resource**의 `value.cert`에 있는 **Certificate**의 `notAfter` 사용", because APISIX 3.7 이상에서 `validity_end`가 없고, 이 값이 실제로 서빙할 **Certificate**의 만료와 직접 일치하기 때문이다.

Admin GET이 404이면 최초 발급이다. 200이면 `value.cert`의 첫 **Certificate**에서 `notAfter`를 읽는다. 타임아웃, 5xx, 깨진 JSON, 인증서 파싱 실패는 발급하지 않고 0이 아닌 종료 코드로 끝낸다. 비교는 `notAfter - now <= Renewal threshold * 86400`이다. 기본 **Renewal threshold**는 30일이고, 남은 시간이 그 값과 같으면 갱신한다.

이 결정은 0002를 대체한다.

### Consequences

* Good, because 어느 **Node**가 **Leader**가 되어도 같은 **SSL resource**를 본다.
* Good, because APISIX가 만료 필드를 제공하지 않아도 실제 서빙 **Certificate**로 판단한다.
* Bad, because Admin API가 실패하거나 **Certificate**를 파싱할 수 없으면 그 **Cycle**은 갱신하지 못한다.
* Bad, because `value.cert`가 fullchain이면 첫 **Certificate**가 leaf라는 전제 위에 있다.

### Confirmation

* bats가 PEM **Certificate**를 쓰는 Admin 대역에서 임계 시각과 같은 경우의 갱신, 임계 시각을 넘는 경우의 생략, 잘못된 인증서의 실패를 확인한다.
* Pebble E2E가 실제 APISIX에서 첫 **Cycle**의 발급과 두 번째 **Cycle**의 갱신을 확인한다.
* 구현에 `validity_end`를 읽는 경로가 없다.

## Pros and Cons of the Options

### **SSL resource**의 `value.cert`에 있는 **Certificate**의 `notAfter` 사용

* Good, because 서빙 대상 **Certificate** 자체를 본다.
* Good, because APISIX 3.7 이상과 맞는다.
* Bad, because `openssl x509` 파싱과 `notAfter` 시각 변환이 필요하다.

### APISIX 3.6에 고정하고 Certwarden이 `validity_end`를 계산해 PUT에 포함

* Good, because 기존 `validity_end` 비교식을 유지할 수 있다.
* Bad, because APISIX 3.7 이상과 호환되지 않는다.
* Bad, because APISIX가 스스로 계산하지 않는 값을 Certwarden이 중복 기록한다.

### 발급 도구의 로컬 파일 만료 사용

* Good, because APISIX 없이 파일만으로 판단할 수 있다.
* Bad, because **Leader**가 바뀌면 그 파일이 없다.
* Bad, because **SSL resource**가 옛 **Certificate**를 서빙하는데도 발급을 건너뛸 수 있다.

### 조회 실패를 만료로 간주

* Good, because API 장애 중에도 갱신을 시도한다.
* Bad, because Admin API 장애가 ACME 발급과 레이트 리밋 소모로 이어진다.

## More Information

* 배포 실패 뒤의 재발급을 막는 복사본은 [0004](0004-issued-copy-before-deploy.md)이다. 그 키는 만료 기준이 아니다.
* 이 ADR은 0002를 대체한다.