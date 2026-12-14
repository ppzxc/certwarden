---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# 발급본은 SSL 리소스를 바꾸기 전에 etcd에 둔다

## Context and Problem Statement

발급은 성공하고 **SSL resource** 반영은 실패하면, 다음 **Cycle**은 서빙 중인 **Certificate**의 옛 만료 시각만 보고 다시 발급한다. **Leader**가 바뀌어도 그 발급본으로 배포만 다시 하려면 발급본을 어디에 둘 것인가?

## Decision Drivers

* **Leader**가 바뀌어도 발급본이 남아 있다.
* 배포 실패가 ACME 재발급으로 이어지지 않는다.
* 갱신 판단의 기준은 [0006](0006-serving-certificate-expiry.md) 그대로다.

## Considered Options

* 같은 etcd의 `/certwarden/issued/<ssl-id>`에 개인키와 fullchain을 둔다
* **Node** 로컬 디스크만 사용
* 배포 실패 시 항상 재발급

## Decision Outcome

Chosen option: "같은 etcd의 `/certwarden/issued/<ssl-id>`에 개인키와 fullchain을 둔다", because APISIX가 이미 개인키를 그 클러스터에 두어 신뢰 경계가 같고, 다음 **Leader**가 노드 로컬 파일을 잃지 않기 때문이다.

쓰기는 **SSL resource**를 바꾸기 전이다. 발급본 쓰기는 락 키 값이 현재 **Cycle**의 marker와 같을 때만 성공하는 etcd txn으로 수행한다. 확인과 쓰기 사이에 **Leader**가 바뀌는 틈을 막기 위해서다. 다음 **Leader**는 발급본의 `recorded_at`이 **SSL resource**의 `value.update_time`보다 클 때만 ACME를 호출하지 않고 배포만 한다. 두 Unix 초가 같으면 더 새롭지 않은 것으로 본다. 발급본이 있는데 `update_time`이 없거나 잘못됐으면 순서를 알 수 없으므로 결과 2로 끝낸다. **SSL resource**가 없고(404) 발급본이 있으면 그것도 배포만 한다. 이 키는 만료 기준이 아니다.

`recorded_at`은 Certwarden **Node**의 시계로 기록한다. 이 비교는 Certwarden이 호출하는 APISIX Admin과 Node 시계가 동기화돼 있다는 운영 전제 위에 있으며, 시계 오차 허용량은 두지 않는다. 허용량은 오래된 발급본으로 더 새 **SSL resource**를 덮을 수 있기 때문이다.

### Consequences

* Good, because 배포 실패 뒤의 **Cycle**이 인증서 레이트 리밋을 다시 쓰지 않는다.
* Bad, because etcd에 개인키가 한 벌 더 있다. 클러스터를 읽을 수 있으면 발급본도 읽을 수 있다.
* Bad, because 발급 성공 후 etcd 쓰기가 실패하면 재발급을 막을 복사본이 없다.

### Confirmation

* 배포 실패를 주입한 다음 **Cycle**이 ACME를 호출하지 않고 **SSL resource**를 갱신한다. 이 확인은 #4의 `run-cycle` 통합에서 수행한다.
* 락을 잃은 **Cycle**의 발급본 쓰기는 marker 비교 txn이 거부한다.
* **SSL resource**가 404이고 발급본이 있으면 발급 없이 배포만 한다.
* 갱신 여부 판단은 서빙 **Certificate**의 `notAfter`만 읽는다.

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
* 만료 기준은 [0006](0006-serving-certificate-expiry.md)이다.
