---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# 발급본은 SSL 리소스를 바꾸기 전에 etcd에 둔다

## Context and Problem Statement

발급은 성공하고 **SSL resource** 반영은 실패하면, 다음 **Cycle**은 옛 `validity_end`만 보고 다시 발급한다. **Leader**가 바뀌어도 그 발급본으로 배포만 다시 하려면 발급본을 어디에 둘 것인가?

## Decision Drivers

* **Leader**가 바뀌어도 발급본이 남아 있다.
* 배포 실패가 ACME 재발급으로 이어지지 않는다.
* 갱신 판단의 기준은 [0002](0002-apisix-expiry-authority.md) 그대로다.

## Considered Options

* 같은 etcd의 `/certwarden/issued/<ssl-id>`에 개인키와 fullchain을 둔다
* **Node** 로컬 디스크만 사용
* 배포 실패 시 항상 재발급

## Decision Outcome

Chosen option: "같은 etcd의 `/certwarden/issued/<ssl-id>`에 개인키와 fullchain을 둔다", because APISIX가 이미 개인키를 그 클러스터에 두어 신뢰 경계가 같고, 다음 **Leader**가 노드 로컬 파일을 잃지 않기 때문이다.

쓰기는 **SSL resource**를 바꾸기 전이다. 다음 **Leader**는 이 값이 **SSL resource**보다 새로우면 ACME를 호출하지 않고 배포만 한다. **SSL resource**가 없고(404) 발급본이 있으면 그것도 배포만 한다. 이 키는 만료 기준이 아니다.

### Consequences

* Good, because 배포 실패 뒤의 **Cycle**이 인증서 레이트 리밋을 다시 쓰지 않는다.
* Bad, because etcd에 개인키가 한 벌 더 있다. 클러스터를 읽을 수 있으면 발급본도 읽을 수 있다.
* Bad, because 발급 성공 후 etcd 쓰기가 실패하면 재발급을 막을 복사본이 없다.

### Confirmation

* 배포 실패를 주입한 다음 **Cycle**이 ACME를 호출하지 않고 **SSL resource**를 갱신한다.
* **SSL resource**가 404이고 발급본이 있으면 발급 없이 배포만 한다.
* 갱신 여부 판단은 `validity_end`만 읽는다.

## Pros and Cons of the Options

### 같은 etcd의 `/certwarden/issued/<ssl-id>`에 개인키와 fullchain을 둔다

* Good, because 어떤 **Node**가 **Leader**가 되어도 같은 발급본을 본다.
* Good, because 신뢰 경계가 APISIX의 개인키 저장소와 같다.
* Bad, because 락 클러스터에 비밀이 추가된다.

### **Node** 로컬 디스크만 사용

* Good, because etcd에 비밀을 더 쓰지 않는다.
* Bad, because **Leader**가 바뀌면 발급본이 없고 재발급이 난다.

### 배포 실패 시 항상 재발급

* Good, because 복사본 저장소가 필요 없다.
* Bad, because 배포 장애가 인증서 레이트 리밋을 소모한다.

## More Information

* 락과 같은 etcd를 쓰는 결정은 [0001](0001-try-lock-on-apisix-etcd.md)이다.
* 만료 기준은 [0002](0002-apisix-expiry-authority.md)이다.
