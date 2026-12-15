#!/bin/sh

_cw_acme_cleanup() {
  if [ -n "${_cw_acme_work_dir:-}" ]; then
    rm -rf "$_cw_acme_work_dir"
  fi
  _cw_acme_work_dir=
  _cw_acme_key_file=
  _cw_acme_fullchain_file=
}

_cw_acme_domains() {
  _cw_acme_domains_json=$(_cw_list_to_json "${CERTWARDEN_DOMAINS:-}") || return 2
  printf '%s' "$_cw_acme_domains_json" | jq -r '.[]'
}

_cw_acme_issue() {
  _cw_acme_cleanup

  if [ -z "${CERTWARDEN_ACME_ACCOUNT_EMAIL:-}" ]; then
    _cw_err "CERTWARDEN_ACME_ACCOUNT_EMAIL is required"
    return 2
  fi
  case $CERTWARDEN_ACME_ACCOUNT_EMAIL in
    *'
'*)
      _cw_err "CERTWARDEN_ACME_ACCOUNT_EMAIL must be one line"
      return 2
      ;;
  esac
  if [ -z "${CERTWARDEN_ACME_SERVER:-}" ]; then
    _cw_err "CERTWARDEN_ACME_SERVER is required"
    return 2
  fi
  case $CERTWARDEN_ACME_SERVER in
    *'
'*)
      _cw_err "CERTWARDEN_ACME_SERVER must be one line"
      return 2
      ;;
  esac

  _cw_acme_dns_hook=${CERTWARDEN_ACME_DNS_HOOK:-dns_cf}
  case $_cw_acme_dns_hook in
    '' | *[!a-z0-9_]* | [!a-z_]*)
      _cw_err "invalid CERTWARDEN_ACME_DNS_HOOK"
      return 2
      ;;
  esac

  _cw_acme_dns_sleep=${CERTWARDEN_ACME_DNS_SLEEP:-}
  if [ -n "$_cw_acme_dns_sleep" ]; then
    case $_cw_acme_dns_sleep in
      *[!0-9]*)
        _cw_err "invalid CERTWARDEN_ACME_DNS_SLEEP"
        return 2
        ;;
    esac
  fi

  _cw_acme_domain_list=$(_cw_acme_domains) || {
    _cw_err "invalid CERTWARDEN_DOMAINS"
    return 2
  }

  _cw_acme_work_dir=$(mktemp -d) || return 2
  _cw_acme_key_file=$_cw_acme_work_dir/key.pem
  _cw_acme_fullchain_file=$_cw_acme_work_dir/fullchain.pem

  set -- \
    --issue \
    --force \
    --server "$CERTWARDEN_ACME_SERVER" \
    --keylength ec-384 \
    --dns "$_cw_acme_dns_hook" \
    --key-file "$_cw_acme_key_file" \
    --fullchain-file "$_cw_acme_fullchain_file"

  if [ -n "$_cw_acme_dns_sleep" ]; then
    set -- "$@" --dnssleep "$_cw_acme_dns_sleep"
  fi
  if [ -n "${CERTWARDEN_ACME_CA_BUNDLE:-}" ]; then
    set -- "$@" --ca-bundle "$CERTWARDEN_ACME_CA_BUNDLE"
  fi

  while IFS= read -r _cw_acme_domain; do
    set -- "$@" --domain "$_cw_acme_domain"
  done << EOF
$_cw_acme_domain_list
EOF

  ACCOUNT_EMAIL=$CERTWARDEN_ACME_ACCOUNT_EMAIL
  export ACCOUNT_EMAIL
  if ! acme.sh "$@"; then
    _cw_acme_cleanup
    return 2
  fi
  if [ ! -s "$_cw_acme_key_file" ] || [ ! -s "$_cw_acme_fullchain_file" ]; then
    _cw_acme_cleanup
    return 2
  fi
  return 0
}
