# Certwarden

여러 **Node**가 인증서 한 장을 하나의 **SSL resource**에 맞춰 두기 위한 경계.

## Language

**Certwarden**:
**Domain set** 하나를 담은 **Certificate**를, 한 **Cycle**의 **Leader**만 발급하고 **SSL resource**에 반영하게 하는 도구.
_Avoid_: certbridge, 봇, 에이전트

**Node**:
**Certwarden**이 APISIX와 함께 동작하는 머신 한 대.
_Avoid_: 서버, 인스턴스, 컨테이너

**Cycle**:
**Node** 하나가 **선점**으로 **Leader**가 되기를 시도하고, 되면 **Certificate**를 **SSL resource**에 맞추는 한 번의 실행.
_Avoid_: 잡, 크론, 런

**선점**:
한 **Cycle**이 **Leader** 자리를 한 번 집는 일.
_Avoid_: 대기, 락 경합

**점유**:
어느 **Cycle**이 이미 **Leader**로서 그 자리를 쥐고 있는 상태.
_Avoid_: 장애, 오류

**Leader**:
그 **Cycle**에서 **Certificate**를 바꿀 독점권을 가진 **Node**.
_Avoid_: 마스터, primary

**Domain set**:
**Certificate** 한 장에 들어가는 이름 전체.
_Avoid_: SAN, 도메인 목록을 인증서 여러 장으로 세는 말

**Certificate**:
**Domain set** 전체를 담아 발급된 인증서 한 장.
_Avoid_: 체인, 키, SSL

**SSL resource**:
그 **Certificate**를 서빙하는 APISIX 객체 하나.
_Avoid_: 사이트, 라우트, 인증서

**Target**:
**Certificate**를 자동화할 프록시나 서빙 시스템. 처음 구현된 **Target**은 etcd를 **Leader** 백엔드로 쓰는 APISIX 클러스터이고, Traefik, Caddy, HAProxy 등은 추후 지원 예정이다.
_Avoid_: 백엔드, 업스트림

**발급본**:
**SSL resource** 반영 실패 뒤 ACME 재발급 없이 복구하려고, 개인키·fullchain·반영 시각과 함께 etcd에 먼저 기록한 **Certificate** 사본. 만료 판단의 기준은 아니다.
_Avoid_: 로컬 인증서, 백업, 만료 시각

**배포 전용**:
**발급본**이 **SSL resource**보다 나중에 반영됐거나 **SSL resource**가 없을 때, ACME 발급 없이 발급본을 반영하는 경로.
_Avoid_: 재발급, 갱신 판단

**Renewal threshold**:
**Certificate**의 남은 수명이 이 값 이하일 때 그 **Certificate**를 갱신 대상으로 보는 기준.
_Avoid_: 만료일
