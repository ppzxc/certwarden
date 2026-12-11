---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# SSL 리소스의 만료 시각만으로 갱신을 판단한다

## Context and Problem Statement

**Leader**가 가진 파일의 **Certificate**와 **SSL resource**가 서빙하는 **Certificate**는 서로 다를 수 있다. 갱신 여부는 어떤 시각으로 판단하고, 조회에 실패하면 발급할 것인가?

## Decision Drivers

* 실제로 서빙 중인 **Certificate**를 기준으로 한다.
* **Leader**가 바뀌어도 판단이 바뀌지 않는다.
* Admin API 장애가 새 발급으로 이어지지 않는다.

## Considered Options

* **SSL resource**의 `validity_end`만 사용
* 발급 도구의 로컬 파일 만료
* 조회 실패를 만료로 간주

## Decision Outcome

Chosen option: "**SSL resource**의 `validity_end`만 사용", because 로컬 파일은 **Leader**가 바뀌면 없고, **SSL resource**가 옛 **Certificate**를 서빙하는데도 발급을 건너뛰게 할 수 있기 때문이다.

GET이 404이면 최초 발급이다. 타임아웃, 5xx, 본문을 읽지 못하는 경우는 발급하지 않고 0이 아닌 종료 코드로 끝낸다. 비교는 `validity_end - now <= Renewal threshold * 86400`이다. 기본 **Renewal threshold**는 30일이고, 남은 시간이 그 값과 같으면 갱신한다.

### Consequences

* Good, because 어느 **Node**가 **Leader**가 되어도 같은 **SSL resource**를 본다.
* Bad, because Admin API가 실패하면 그 **Cycle**은 갱신하지 못한다.
* Bad, because `validity_end`를 채우지 않는 APISIX에서는 이 판단이 성립하지 않는다.

### Confirmation

* bats가 Admin API 대용 HTTP로 404, 5xx, 임계 시각과 같은 경우의 갱신, 임계 시각을 넘는 경우의 생략을 확인한다.
* 갱신 판단 코드가 로컬 인증서 파일의 만료를 읽지 않는다.

## Pros and Cons of the Options

### **SSL resource**의 `validity_end`만 사용

* Good, because 서빙 중인 **Certificate**를 직접 본다.
* Good, because 리소스 없음(404)과 조회 실패가 다른 결과다.
* Bad, because APISIX가 이 필드를 채워야 한다.

### 발급 도구의 로컬 파일 만료

* Good, because APISIX 없이 파일만으로 판단할 수 있다.
* Bad, because **Leader**가 바뀌면 그 파일이 없다.
* Bad, because **SSL resource**가 옛 **Certificate**를 서빙하는데도 **Cycle**이 발급을 건너뛸 수 있다.

### 조회 실패를 만료로 간주

* Good, because API 장애 중에도 갱신을 시도한다.
* Bad, because Admin API 장애가 ACME 발급과 레이트 리밋 소모로 이어진다.

## More Information

* 배포 실패 뒤의 재발급을 막는 복사본은 [0004](0004-issued-copy-before-deploy.md)이다. 그 키는 만료 기준이 아니다.
