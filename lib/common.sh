#!/bin/sh
_cw_log() {
  printf '%s\n' "$*"
}

_cw_err() {
  printf '%s\n' "$*" >&2
}

_cw_cycle_failed_event() {
  # The subshell keeps a broken stderr pipe from killing the caller before cleanup.
  (
    _cw_event_domains=$(printf '%s' "$4" | tr -d '[:space:]')
    _cw_err "CERTWARDEN_EVENT result=failed action=${1:-unknown} stage=$2 rc=$3 domains=${_cw_event_domains:-unknown}"
  ) || true
}

_cw_die() {
  _cw_err "$*"
  exit 1
}

_cw_list_trim() {
  printf '%s' "$1" | sed 's/^[ \t]*//; s/[ \t]*$//'
}

_cw_list_to_json() {
  _cw_list_value=$1
  case $_cw_list_value in
    *'
'*) return 2 ;;
  esac
  _cw_list_json=[]
  _cw_list_rest=$_cw_list_value
  while :; do
    case $_cw_list_rest in
      *,*)
        _cw_list_item=${_cw_list_rest%%,*}
        _cw_list_rest=${_cw_list_rest#*,}
        _cw_list_more=1
        ;;
      *)
        _cw_list_item=$_cw_list_rest
        _cw_list_more=0
        ;;
    esac
    _cw_list_item=$(_cw_list_trim "$_cw_list_item")
    [ -n "$_cw_list_item" ] || return 2
    _cw_list_json=$(printf '%s' "$_cw_list_json" | jq -c \
      --arg item "$_cw_list_item" \
      'if index($item) then .
       else .+[$item] end' 2> /dev/null) || return 2
    [ "$_cw_list_more" -eq 0 ] && break
  done
  printf '%s\n' "$_cw_list_json"
}
