# Target: APISIX with an etcd lock backend.
FROM alpine:3.23

ARG ETCD_VERSION=v3.7.4
ARG TARGETARCH

RUN apk add --no-cache \
  ca-certificates \
  coreutils \
  curl \
  jq \
  openssl \
  socat \
  tar \
  tzdata

COPY scripts/verify-etcd-archive.sh /tmp/verify-etcd-archive.sh
COPY third_party/etcd/v3.7.4/SHA256SUMS /tmp/SHA256SUMS
RUN set -eu; \
  set -o pipefail; \
  arch="${TARGETARCH:?TARGETARCH is required}"; \
  name="etcd-${ETCD_VERSION}-linux-${arch}.tar.gz"; \
  curl -fsSL -o "/tmp/${name}" "https://github.com/etcd-io/etcd/releases/download/${ETCD_VERSION}/${name}"; \
  sh /tmp/verify-etcd-archive.sh /tmp/SHA256SUMS "/tmp/${name}"; \
  tar -xzf "/tmp/${name}" -C /tmp; \
  mv "/tmp/etcd-${ETCD_VERSION}-linux-${arch}/etcdctl" /usr/local/bin/etcdctl; \
  chmod 755 /usr/local/bin/etcdctl; \
  rm -rf "/tmp/${name}" "/tmp/etcd-${ETCD_VERSION}-linux-${arch}" /tmp/SHA256SUMS /tmp/verify-etcd-archive.sh

COPY third_party/acme.sh /tmp/acme.sh-src
ENV AUTO_UPGRADE=0 \
  LE_WORKING_DIR=/usr/lib/acme.sh \
  LE_CONFIG_HOME=/var/lib/certwarden/acme
# hadolint ignore=DL3003
RUN set -eu; \
  cd /tmp/acme.sh-src; \
  ./acme.sh --install --nocron --noprofile \
    --home /usr/lib/acme.sh \
    --config-home /var/lib/certwarden/acme; \
  ln -sf /usr/lib/acme.sh/acme.sh /usr/local/bin/acme.sh; \
  rm -rf /tmp/acme.sh-src

COPY bin /opt/certwarden/bin
COPY lib /opt/certwarden/lib
COPY plugins /opt/certwarden/plugins
RUN chmod 755 /opt/certwarden/bin/certwarden \
  && ln -sf /opt/certwarden/bin/certwarden /usr/local/bin/certwarden

WORKDIR /opt/certwarden
