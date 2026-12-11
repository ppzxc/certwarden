---
status: "accepted"
date: 2026-12-11
decision-makers: ppzxc
---

# 업스트림 모듈은 커밋 gitlink로 고정한다

## Context and Problem Statement

acme.sh는 패키지 매니저가 없는 git 소스 모듈이고, etcdctl은 릴리스 바이너리다. 태그가 다른 커밋을 가리키도록 바뀌어도 빌드는 같은 입력을 써야 한다. 각 산출물의 버전은 어디에, 어떤 형식으로 고정할 것인가?

## Decision Drivers

* 핀은 불변 참조다. 이동할 수 있는 태그는 핀이 아니다.
* 그 산출물 종류에 대해 도구가 이미 읽는 형식만 쓴다.
* 검증이 실패하면 설치를 진행하지 않는다.
* 설치 뒤에 도구가 스스로 버전을 올리지 않는다.

## Considered Options

* acme.sh는 submodule gitlink, etcdctl은 공식 `SHA256SUMS`
* `versions.lock` 같은 자체 형식
* GitHub archive tarball의 sha256
* 브랜치를 따라가는 submodule
* 공식 acme.sh 이미지
* etcd 소스 저장소를 submodule로 받기

## Decision Outcome

Chosen option: "acme.sh는 submodule gitlink, etcdctl은 공식 `SHA256SUMS`", because gitlink의 커밋 SHA는 그 트리의 내용 해시이고, etcdctl은 소스가 아니라 업스트림이 체크섬을 붙인 릴리스 바이너리이기 때문이다.

acme.sh 핀은 `third_party/acme.sh`의 gitlink `b97f768379c96213161ff2f8d2ae8a67dbf0411b`이다. 서명된 태그 `3.1.8`이 이 커밋을 가리킨다. 서명 키 지문은 `SHA256:M60qVafm/NUywQHXAkoQcj2v6KgkfrdSXv6mPejUUeE`이다. 검증용 공개키는 `third_party/acme-allowed_signers`에 두고, 서브모듈 안의 키 파일은 신뢰 앵커로 쓰지 않는다. 이미지 빌드는 이 트리를 복사해 설치하고 `AUTO_UPGRADE=0`이다.

etcdctl 핀은 `v3.7.4`이다. `third_party/etcd/v3.7.4/SHA256SUMS`는 그 릴리스의 공식 체크섬 파일이고, 빌드는 `sha256sum -c`로 확인한다.

### Consequences

* Good, because 태그 이동과 `AUTO_UPGRADE`가 빌드 입력을 바꾸지 못한다.
* Good, because clone이 acme.sh 소스를 포함하고, 별도의 락 파일 해석기가 필요 없다.
* Bad, because 이 저장소를 받을 때 `git submodule update --init`이 필요하다.
* Bad, because 버전을 올릴 때마다 gitlink와 체크섬을 같이 바꾸고, acme.sh는 태그 서명을 다시 검증해야 한다.

### Confirmation

* `git ls-files -s third_party/acme.sh`가 `160000 b97f768379c96213161ff2f8d2ae8a67dbf0411b`이다.
* `third_party/acme-allowed_signers`로 `git verify-tag 3.1.8`을 하면 그 태그가 위 커밋을 가리킨다.
* 이미지 빌드가 etcd 아카이브를 `SHA256SUMS`로 검증한다.
* 설치된 acme.sh의 `AUTO_UPGRADE`가 0이다.

## Pros and Cons of the Options

### acme.sh는 submodule gitlink, etcdctl은 공식 `SHA256SUMS`

git은 외부 저장소를 슈퍼프로젝트 트리의 gitlink(모드 `160000`)로 한 커밋에 고정한다. etcd 릴리스는 `SHA256SUMS`를 함께 배포한다.

* Good, because 커밋 SHA가 acme.sh 트리의 내용 주소다.
* Good, because etcd 바이너리 핀은 업스트림이 게시한 체크섬 파일을 그대로 쓴다.
* Bad, because 저장소 작업에 submodule 절차가 들어온다.

### `versions.lock` 같은 자체 형식

* Good, because 사람이 읽기 쉬운 파일 하나에 버전을 모을 수 있다.
* Bad, because 이 파일명은 Palantir Gradle 플러그인 `gradle-consistent-versions`의 락이고, 셸 도구나 컨테이너 빌드가 읽는 공통 규격이 아니다.

### GitHub archive tarball의 sha256

* Good, because 다운로드한 바이트를 검사한다.
* Bad, because GitHub의 archive 생성 방식이 바뀌면 같은 커밋도 해시가 달라질 수 있다.

### 브랜치를 따라가는 submodule

* Good, because `submodule update --remote`로 새 커밋을 받기 쉽다.
* Bad, because 다음 fetch에서 핀이 움직인다.

### 공식 acme.sh 이미지

* Good, because 런타임 의존성이 이미지 안에 들어 있다.
* Bad, because 그 Dockerfile의 기본값은 `AUTO_UPGRADE=1`이라 태그 이미지 안에서도 스크립트가 바뀐다.

### etcd 소스 저장소를 submodule로 받기

* Good, because etcdctl을 소스에서 빌드할 수 있다.
* Bad, because 필요한 것은 릴리스 바이너리와 공식 체크섬이다.

## More Information

* 2026-12-11에 `git verify-tag 3.1.8`이 위 키로 성공했다.
* 템플릿은 [MADR 4.0.0](https://github.com/adr/madr/blob/4.0.0/template/adr-template.md)이다.
