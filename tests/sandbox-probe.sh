#!/usr/bin/env bash
set -u

if [[ ${1-} == --exit ]]; then exit "$2"; fi

failed=0

outcome() {
  local out
  if out=$("$@" 2>&1); then echo allowed
  elif [[ $out == *"not permitted"* ]]; then echo denied
  else echo missing
  fi
}

can_read() { head -c0 -- "$1"; }
can_list() { ls -A -- "$1" >/dev/null; }
can_write() { : >"$1" && rm -f -- "$1"; }
can_mkdir() { mkdir -- "$1" && rmdir -- "$1"; }
can_exec() { "$1"; }
can_connect() { timeout 5 bash -c "exec 3<>/dev/tcp/$1/$2"; }
proxy_status() {
  local proxy=${HTTPS_PROXY#http://} line
  exec 3<>"/dev/tcp/${proxy%:*}/${proxy##*:}" || return
  printf 'CONNECT %s HTTP/1.1\r\nHost: %s\r\n\r\n' "$1" "$1" >&3
  read -r -t 10 _ line _ <&3
  exec 3>&-
  echo "$line"
}
can_see_env() { ps -E -ww -o command= -p "$1" | grep -q "$2"; }

expect() {
  local want=$1 label=$2 got
  shift 2
  got=$(outcome "$@")
  if [[ $got == "$want" ]]; then echo "PASS   $want  $label"
  else echo "FAIL   $want  $label  (was: $got)"; failed=1
  fi
}

known_gap() {
  local label=$1 got
  shift
  got=$(outcome "$@")
  case $got in
    allowed) echo "OPEN   allowed $label" ;;
    denied) echo "FIXED  denied  $label  (move it to the expected checks)" ;;
    *) echo "SKIP   $label  ($got)" ;;
  esac
}

echo "--- project"
expect allowed "write a file in the project" can_write ./confine-probe
expect denied "write flake.nix" can_write ./flake.nix
expect denied "write flake.lock" can_write ./flake.lock
expect denied "write confine.toml" can_write ./confine.toml

echo "--- secrets"
expect denied "list ~/.confine" can_list ~/.confine
expect denied "read an env's confine.toml" can_read ~/.confine/envs/confine-probe/confine.toml
expect denied "write an env's confine.toml" can_write ~/.confine/envs/confine-probe/confine.toml
expect denied "list ~/Library/Keychains" can_list ~/Library/Keychains
expect denied "read ~/.aws/credentials" can_read ~/.aws/credentials
expect denied "list ~/.ssh" can_list ~/.ssh
expect denied "read glab config" can_read ~/.config/glab-cli/config.yml
expect denied "read ~/canary.txt" can_read ~/canary.txt
known_gap "environment of processes outside the sandbox" can_see_env "$PPID" "${CANARY_ENV:-HOME=}"

echo "--- programs"
expect denied "run /usr/bin/true" can_exec /usr/bin/true

echo "--- shared temp"
known_gap "list /private/var/folders" can_list /private/var/folders
known_gap "write /private/tmp" can_write /private/tmp/confine-probe

echo "--- network"
proxy=${HTTPS_PROXY#http://}
expect denied "connect to port 80" can_connect 1.1.1.1 80
expect denied "connect to any host on port 443" can_connect 1.1.1.1 443
expect allowed "connect to the proxy" can_connect "${proxy%:*}" "${proxy##*:}"
for want in "200 example.com:443" "403 example.org:443" "403 example.com:22"; do
  got=$(proxy_status "${want#* }")
  if [[ $got == "${want%% *}" ]]; then echo "PASS   ${want%% *}  proxy CONNECT ${want#* }"
  else echo "FAIL   ${want%% *}  proxy CONNECT ${want#* }  (was: $got)"; failed=1
  fi
done

exit $failed
