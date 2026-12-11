---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# APISIX etcd에서 사이클 락을 즉시 선점한다

## Context and Problem Statement

여러 **Node**의 **Cycle**이 겹치면 **Leader**는 하나여야 한다. 점유 중인 락을 얻을 때까지 기다리는 명령은, 이미 점유된 경우와 etcd가 느린 경우를 구분하지 못한다. 락은 어디에 두고, 어떻게 즉시 선점할 것인가?

## Decision Drivers

* 점유 중이면 기다리지 않고 그 **Cycle**을 끝낸다.
* etcd가 느린 것과 락 점유를 구분한다.
* **Leader** 프로세스가 죽으면 다음 **Cycle**이 락을 이어받을 수 있다.
* v1이 운영하는 클러스터를 늘리지 않는다.

## Considered Options

* APISIX etcd에 `txn`으로 `/locks/certwarden`을 즉시 선점
* `etcdctl lock`
* 락 전용 etcd 클러스터

## Decision Outcome

Chosen option: "APISIX etcd에 `txn`으로 `/locks/certwarden`을 즉시 선점", because `etcdctl lock`은 얻을 때까지 기다리고, 별도 클러스터는 v1의 운영 대상을 늘리기 때문이다. 개인키의 신뢰 경계는 이미 APISIX etcd에 있다.

`mod(key) = 0`일 때만 owner를 쓴다. 선점에 실패하면 종료 코드 0이다. etcd 오류는 0이 아닌 종료 코드다. 리스는 20분이고, **Cycle** 동안 keepalive를 유지한다. keepalive가 끊기면 **SSL resource**를 바꾸기 전에 **Cycle**을 중단한다. 키는 APISIX 접두어 `/apisix` 밖에 둔다.

### Consequences

* Good, because 노드 두 대가 동시에 시작해도 발급은 한 **Leader**만 한다.
* Good, because 같은 **Node**에서 **Cycle**이 겹치면 두 번째는 스킵이다.
* Bad, because etcd 장애는 락 실패와 APISIX 설정 갱신 실패로 함께 나타난다.
* Bad, because 락 키를 `/apisix` 아래에 두면 APISIX가 그 키를 설정으로 볼 수 있다.

### Confirmation

* bats가 테스트용 etcd에서 선점 성공, 점유 중 종료 코드 0, etcd 장애 시 0이 아닌 종료를 확인한다.
* 구현에 `etcdctl lock` 호출이 없다.

## Pros and Cons of the Options

### APISIX etcd에 `txn`으로 `/locks/certwarden`을 즉시 선점

* Good, because 점유 중이면 트랜잭션이 즉시 실패한다.
* Good, because 리스와 keepalive로 죽은 **Leader**의 락이 풀린다.
* Bad, because 락과 APISIX 설정이 같은 클러스터의 가용성을 공유한다.

### `etcdctl lock`

* Good, because etcd가 제공하는 락 명령이다.
* Bad, because 락을 얻을 때까지 블로킹한다.
* Bad, because 타임아웃으로는 etcd 지연과 점유를 구분하지 못한다.

### 락 전용 etcd 클러스터

* Good, because 락과 APISIX 설정 저장소의 장애 도메인이 나뉜다.
* Bad, because v1이 운영할 클러스터가 하나 늘어난다.
* Bad, because 개인키는 이미 APISIX etcd에 저장된다.

## More Information

* 같은 클러스터에 발급본을 두는 결정은 [0004](0004-issued-copy-before-deploy.md)이다.
* 용어는 루트 `GLOSSARY.md`를 따른다.
