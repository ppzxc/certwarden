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

# acme.sh creates its log with the current umask, so the file must exist with mode 0600 first.
# A default ACL on the directory overrides umask, so chmod the file after creating it too.
_cw_acme_prepare_log() (
  umask 077
  [ ! -L "$1" ] || exit 1
  if [ -e "$1" ]; then
    [ -f "$1" ] && chmod 600 "$1" || exit 1
    if [ "$(wc -c < "$1")" -gt 1048576 ]; then
      mv -fT "$1" "$1.1" || exit 1
    fi
  fi
  : >> "$1" && chmod 600 "$1"
)

_cw_acme_report_failure() {
  _cw_err "acme.sh failed with exit code $1"
  # The character filter keeps control characters and CERTWARDEN_EVENT out of the line.
  _cw_acme_response=$(LC_ALL=C awk '
    { gsub(/[^A-Za-z0-9 ,:;=.\/+-]/, "") }
    /^HTTP\// { status = $2; type = retry = ""; next }
    {
      name = tolower($0)
      sub(/:.*/, "", name)
      value = $0
      sub(/^[^:]*: */, "", value)
    }
    name == "content-type" { type = ", content-type " value }
    name == "retry-after" { retry = ", retry-after " value }
    END { if (status != "") print "status " status type retry }
  ' "$_cw_acme_work_dir/http.header" 2> /dev/null) || _cw_acme_response=
  _cw_err "last HTTP response: ${_cw_acme_response:-none}"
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

  _cw_acme_log_file=${CERTWARDEN_ACME_LOG_FILE:-}
  case $_cw_acme_log_file in
    *'
'* | [!/]*)
      _cw_err "invalid CERTWARDEN_ACME_LOG_FILE"
      return 2
      ;;
  esac

  _cw_acme_domain_list=$(_cw_acme_domains) || {
    _cw_err "invalid CERTWARDEN_DOMAINS"
    return 2
  }

  if [ -n "$_cw_acme_log_file" ] && ! _cw_acme_prepare_log "$_cw_acme_log_file"; then
    _cw_err "cannot prepare CERTWARDEN_ACME_LOG_FILE as a writable regular file"
    return 2
  fi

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
  _cw_acme_rc=0
  # acme.sh saves --log and --log-level in account.conf, but not these variables.
  # An inherited DEBUG=2 or OUTPUT_INSECURE=1 would print credentials.
  HTTP_HEADER=$_cw_acme_work_dir/http.header LOG_FILE=$_cw_acme_log_file LOG_LEVEL=2 \
    DEBUG='' OUTPUT_INSECURE='' acme.sh "$@" || _cw_acme_rc=$?
  if [ "$_cw_acme_rc" -ne 0 ]; then
    _cw_acme_report_failure "$_cw_acme_rc"
    _cw_acme_cleanup
    return 2
  fi
  if [ ! -s "$_cw_acme_key_file" ] || [ ! -s "$_cw_acme_fullchain_file" ]; then
    _cw_err "acme.sh exited 0 without writing the key and fullchain"
    _cw_acme_cleanup
    return 2
  fi
  return 0
}
