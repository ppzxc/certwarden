---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# 자동 발급과 갱신 검증은 Pebble 하네스가 한다

## Context and Problem Statement

발급과 갱신이 되는지는 코드가 매번 확인해야 한다. Let's Encrypt 스테이징은 공개 DNS와 Cloudflare 토큰이 필요하고, 인증서 수명이 길어 한 번의 실행 안에서 갱신 분기가 열리지 않는다. 어떤 하네스가 그 증명을 맡을 것인가?

## Decision Drivers

* 시크릿과 공개 DNS 없이 발급과 갱신을 증명한다.
* 증명하는 챌린지 경로는 운영과 같이 DNS-01이다.
* bats가 보는 락, 만료 판단, 배포 JSON과 ACME 발급을 한 층에 두지 않는다.
* 운영용 Compose와 테스트 하네스를 한 파일에 넣지 않는다.

## Considered Options

* Pebble과 challtestsrv를 쓰는 Docker 하네스
* CI가 Let's Encrypt 스테이징을 직접 호출
* bats가 ACME까지 호출

## Decision Outcome

Chosen option: "Pebble과 challtestsrv를 쓰는 Docker 하네스", because Pebble은 Let's Encrypt의 ACME 테스트 CA이고 인증서 수명을 1시간으로 줄일 수 있어, 기본 **Renewal threshold** 30일보다 짧아 발급 직후의 다음 **Cycle**이 갱신하기 때문이다.

하네스는 브리지 네트워크에 Pebble, challtestsrv, etcd, APISIX, **Certwarden**을 둔다. DNS-01 응답은 challtestsrv 관리 API로 넣는다. Cloudflare 훅은 호출하지 않는다. 테스트는 두 번째 **Cycle** 뒤 **SSL resource**가 서빙하는 **Certificate**가 바뀌었는지 본다. Let's Encrypt 스테이징 발급은 토큰과 도메인이 있는 수동 실행으로 남긴다. `docker/apisix/docker-compose.yml`은 **Node** 한 대이고 `network_mode: host`이다. 하네스 파일은 그 파일과 별도다.

### Consequences

* Good, because 발급과 갱신을 한 번의 자동 실행으로 본다.
* Bad, because Cloudflare DNS 훅 자체는 이 하네스가 증명하지 않는다.
* Bad, because Pebble 수명이 짧아 하네스 안의 후속 **Cycle**은 갱신 조건에 들어간다. 임계값을 넘겨 생략하는 분기는 bats가 본다.

### Confirmation

* E2E가 첫 **Cycle**의 발급과 다음 **Cycle**의 갱신 뒤 **SSL resource**가 서빙하는 **Certificate**가 바뀌었는지 단언한다.
* bats 테스트에 ACME 호출이 없다.
* `docker/apisix/docker-compose.yml`은 노드 한 대의 host 네트워크 템플릿이고, 3노드를 한 파일로 띄우지 않는다.

## Pros and Cons of the Options

### Pebble과 challtestsrv를 쓰는 Docker 하네스

* Good, because 인증서 수명과 DNS 응답을 테스트 안에서 통제한다.
* Good, because ACME 프로토콜과 DNS-01 경로는 운영과 같다.
* Bad, because Cloudflare 자격 증명으로 레코드를 쓰는 훅은 범위 밖이다.

### CI가 Let's Encrypt 스테이징을 직접 호출

* Good, because CA가 운영 스테이징과 같다.
* Bad, because 시크릿과 공개 DNS가 없으면 실행되지 않는다.
* Bad, because 수명이 약 90일이라 다음 **Cycle**이 갱신 분기로 들어가지 않는다.

### bats가 ACME까지 호출

* Good, because 테스트 도구가 bats 하나다.
* Bad, because 락, 만료 판단, 배포 페이로드와 실제 발급이 한 층에 섞인다.

## More Information

* 만료 판단은 [0006](0006-serving-certificate-expiry.md)이다.
* bats는 이 결정의 Confirmation대로 ACME를 호출하지 않는다.
