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
  _cw_acme_domains_input=${DOMAINS:-}
  case $_cw_acme_domains_input in
    *'
'*) return 2 ;;
  esac
  printf '%s' "$_cw_acme_domains_input" | jq -Rr '
    split(",")
    | map(gsub("^[ \t]+|[ \t]+$"; ""))
    | if length == 0 or any(. == "")
      then error("empty Domain set")
      else .
      end
    | reduce .[] as $domain ([];
        if index($domain) then . else . + [$domain] end)
    | .[]
  ' 2> /dev/null
}

_cw_acme_issue() {
  case ${1:-} in
    issue | renew) ;;
    *) return 2 ;;
  esac
  _cw_acme_cleanup

  if [ -z "${ACME_ACCOUNT_EMAIL:-}" ]; then
    _cw_err "ACME_ACCOUNT_EMAIL is required"
    return 2
  fi
  if [ -z "${ACME_SERVER:-}" ]; then
    _cw_err "ACME_SERVER is required"
    return 2
  fi
  case $ACME_ACCOUNT_EMAIL in
    *'
'*) return 2 ;;
  esac
  case $ACME_SERVER in
    *'
'*) return 2 ;;
  esac

  _cw_acme_dns_hook=${ACME_DNS_HOOK:-dns_cf}
  case $_cw_acme_dns_hook in
    '' | *[!a-z0-9_]* | [!a-z_]*)
      _cw_err "invalid ACME_DNS_HOOK"
      return 2
      ;;
  esac

  _cw_acme_domain_file=$(mktemp) || return 2
  if ! _cw_acme_domains > "$_cw_acme_domain_file"; then
    rm -f "$_cw_acme_domain_file"
    _cw_err "invalid DOMAINS"
    return 2
  fi

  _cw_acme_work_dir=$(mktemp -d) || {
    rm -f "$_cw_acme_domain_file"
    return 2
  }
  _cw_acme_key_file=$_cw_acme_work_dir/key.pem
  _cw_acme_fullchain_file=$_cw_acme_work_dir/fullchain.pem

  set -- \
    --issue \
    --force \
    --server "$ACME_SERVER" \
    --keylength ec-384 \
    --dns "$_cw_acme_dns_hook" \
    --key-file "$_cw_acme_key_file" \
    --fullchain-file "$_cw_acme_fullchain_file"

  if [ -n "${ACME_DNS_SLEEP:-}" ]; then
    case $ACME_DNS_SLEEP in
      '' | *[!0-9]*)
        rm -f "$_cw_acme_domain_file"
        _cw_acme_cleanup
        _cw_err "invalid ACME_DNS_SLEEP"
        return 2
        ;;
    esac
    set -- "$@" --dnssleep "$ACME_DNS_SLEEP"
  fi

  if [ -n "${CA_BUNDLE:-}" ]; then
    set -- "$@" --ca-bundle "$CA_BUNDLE"
  fi

  while IFS= read -r _cw_acme_domain; do
    set -- "$@" --domain "$_cw_acme_domain"
  done < "$_cw_acme_domain_file"
  rm -f "$_cw_acme_domain_file"

  ACCOUNT_EMAIL=$ACME_ACCOUNT_EMAIL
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
