#!/bin/sh
# acme.sh DNS-01 hook for the Pebble challtestsrv management API.

_cw_challtestsrv_host() {
  _cw_challtestsrv_host_value=$1
  case $_cw_challtestsrv_host_value in
    *.) printf '%s\n' "$_cw_challtestsrv_host_value" ;;
    *) printf '%s.\n' "$_cw_challtestsrv_host_value" ;;
  esac
}

_cw_challtestsrv_post() {
  _cw_challtestsrv_path=$1
  _cw_challtestsrv_payload=$2
  curl --silent --show-error --fail \
    --header 'Content-Type: application/json' \
    --data-binary "$_cw_challtestsrv_payload" \
    "${CHALLTESTSRV_URL:?CHALLTESTSRV_URL is required}$_cw_challtestsrv_path" \
    > /dev/null
}

dns_challtestsrv_add() {
  _cw_challtestsrv_add_host=$(_cw_challtestsrv_host "$1") || return 1
  _cw_challtestsrv_add_payload=$(jq -cn \
    --arg host "$_cw_challtestsrv_add_host" \
    --arg value "$2" \
    '{host: $host, value: $value}') || return 1
  _cw_challtestsrv_post /set-txt "$_cw_challtestsrv_add_payload"
}

dns_challtestsrv_rm() {
  _cw_challtestsrv_rm_host=$(_cw_challtestsrv_host "$1") || return 1
  _cw_challtestsrv_rm_payload=$(jq -cn \
    --arg host "$_cw_challtestsrv_rm_host" \
    '{host: $host}') || return 1
  _cw_challtestsrv_post /clear-txt "$_cw_challtestsrv_rm_payload"
}
