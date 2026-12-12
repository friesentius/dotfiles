#!/usr/bin/env bash
# Exercise the Herdr plugin installer with stub herdr, rustc, and rustup
# binaries. No network and no real plugin builds.
set -euo pipefail

setup=${1:?path to setup.sh}
[[ -f $setup ]] || {
  printf 'missing setup script: %s\n' "$setup" >&2
  exit 1
}

root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  printf '%s\n' '--- stdout ---' >&2
  cat "$out" >&2 || true
  printf '%s\n' '--- stderr ---' >&2
  cat "$err" >&2 || true
  printf '%s\n' '--- herdr log ---' >&2
  cat "$log" >&2 || true
  exit 1
}

new_home() {
  home=$root/home
  rm -rf "$home"
  mkdir -p "$home/.local/bin" "$home/.cargo/bin"
  log=$root/herdr.log
  out=$root/stdout
  err=$root/stderr
  list=$root/plugins.json
  : > "$log"
  cat > "$home/.local/bin/herdr" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "${HERDR_STUB_LOG:?}"
case "$1 $2" in
  "plugin list")
    if [ "${HERDR_STUB_LIST_FAIL:-}" = 1 ]; then
      printf 'list failed\n' >&2
      exit 1
    fi
    cat "${HERDR_STUB_LIST:?}"
    ;;
  "plugin install")
    case " $* " in
      *" cantona/herdr-revive "*)
        if [ "${HERDR_STUB_FAIL_REVIVE:-}" = 1 ]; then
          printf 'build failed\n' >&2
          exit 1
        fi
        ;;
    esac
    ;;
  "server reload-config")
    if [ "${HERDR_STUB_RELOAD:-down}" = down ]; then
      printf '%s\n' '{"error":{"code":"server_not_running","message":"no herdr server is running"}}'
      exit 1
    fi
    if [ "${HERDR_STUB_RELOAD:-down}" = bad ]; then
      printf '%s\n' '{"error":{"code":"reload_failed","message":"config is invalid"}}'
      exit 1
    fi
    printf '%s\n' '{"result":{"status":"applied"}}'
    ;;
  *)
    printf 'unexpected herdr args: %s\n' "$*" >&2
    exit 9
    ;;
esac
EOF
  chmod 755 "$home/.local/bin/herdr"
}

write_rustc() {
  local mode=$1
  cat > "$home/.cargo/bin/rustc" <<EOF
#!/bin/sh
if [ "\$RUSTUP_TOOLCHAIN" = stable ] || [ "$mode" = new ]; then
  printf '%s\n' 'rustc 1.100.0 (stub)'
else
  printf '%s\n' 'rustc 1.83.0 (stub)'
fi
EOF
  cat > "$home/.cargo/bin/cargo" <<'EOF'
#!/bin/sh
printf '%s\n' 'cargo 1.100.0 (stub)'
EOF
  chmod 755 "$home/.cargo/bin/rustc" "$home/.cargo/bin/cargo"
}

write_rustup() {
  cat > "$home/.cargo/bin/rustup" <<'EOF'
#!/bin/sh
printf 'rustup %s\n' "$*" >> "${HERDR_STUB_LOG:?}"
exit 0
EOF
  chmod 755 "$home/.cargo/bin/rustup"
}

write_curl_installer() {
  cat > "$home/.local/bin/curl" <<'EOF'
#!/bin/sh
dest=
prev=
for arg in "$@"; do
  if [ "$prev" = "-o" ]; then
    dest=$arg
  fi
  prev=$arg
done
[ -n "$dest" ] || exit 2
cat > "$dest" <<'INSTALLER'
#!/bin/sh
mkdir -p "$HOME/.cargo/bin"
printf 'export PATH="%s/.cargo/bin:$PATH"\n' "$HOME" > "$HOME/.cargo/env"
cat > "$HOME/.cargo/bin/rustc" <<'RS'
#!/bin/sh
printf '%s\n' 'rustc 1.100.0 (installed)'
RS
cat > "$HOME/.cargo/bin/cargo" <<'RS'
#!/bin/sh
printf '%s\n' 'cargo 1.100.0 (installed)'
RS
chmod 755 "$HOME/.cargo/bin/rustc" "$HOME/.cargo/bin/cargo"
INSTALLER
  chmod 755 "$dest"
EOF
  chmod 755 "$home/.local/bin/curl"
}

empty_list() {
  printf '%s\n' '{"result":{"plugins":[]}}' > "$list"
}

plugin_json() {
  local id=$1 ref=$2 commit=$3 repo=$4
  printf '{"plugin_id":"%s","source":{"requested_ref":"%s","resolved_commit":"%s","repo":"%s"}}' \
    "$id" "$ref" "$commit" "$repo"
}

run_setup() {
  local status=0
  : > "$log"
  env -u RUSTUP_TOOLCHAIN -u CARGO_HOME -u RUSTUP_HOME \
    HOME="$home" \
    HERDR_STUB_LOG="$log" \
    HERDR_STUB_LIST="$list" \
    HERDR_STUB_RELOAD="${HERDR_STUB_RELOAD:-down}" \
    HERDR_STUB_LIST_FAIL="${HERDR_STUB_LIST_FAIL:-}" \
    HERDR_STUB_FAIL_REVIVE="${HERDR_STUB_FAIL_REVIVE:-}" \
    PATH=/usr/bin:/bin \
    bash "$setup" >"$out" 2>"$err" || status=$?
  return "$status"
}

expect_status() {
  local want=$1
  local status=0
  run_setup || status=$?
  [[ $status -eq $want ]] || fail "exit $status, want $want"
}

expect_installs() {
  local line repo rev
  local -a expected=()
  while read -r line; do
    [[ -n $line ]] || continue
    repo=$(printf '%s\n' "$line" | awk '{ print $3 }')
    rev=$(printf '%s\n' "$line" | awk '{ print $4 }')
    expected+=("plugin install $repo --yes --ref $rev")
  done <<< "$1"
  local got
  got=$(grep '^plugin install ' "$log" || true)
  local joined="" item
  for item in "${expected[@]}"; do
    joined+="$item"$'\n'
  done
  [[ $got$'\n' == "$joined" ]] || fail "install args differ
want:
$joined
got:
$got"
}

all_pins() {
  grep '^install_plugin ' "$setup"
}

new_home
rm -f "$home/.local/bin/herdr"
write_rustc new
empty_list
HERDR_STUB_RELOAD=down
expect_status 1
grep -q 'Install Herdr and put it on PATH' "$err" || fail "missing herdr hint"

new_home
write_rustc new
empty_list
HERDR_STUB_RELOAD=down
expect_status 0
expect_installs "$(all_pins)"
grep -q 'Herdr is not running' "$out" || fail "server-down reload was treated as a failure"
if grep -q rustup "$log"; then
  fail "rustup ran even though rustc was new enough"
fi
[[ $(grep -c '^plugin install ' "$log") -eq 7 ]] || fail "expected 7 installs"

new_home
write_rustc new
{
  plugin_json unrelated \
    4556fc0e7d4895fd8c86a1727dd9104c39e6e7d4 \
    4556fc0e7d4895fd8c86a1727dd9104c39e6e7d4 \
    herdr-splits.nvim
  printf ','
  plugin_json herdr-last \
    f2b19df23464cc4662d917d77410fea05480f102 \
    f2b19df23464cc4662d917d77410fea05480f102 \
    herdr-last
} > "$root/body.json"
printf '{"result":{"plugins":[%s]}}\n' "$(cat "$root/body.json")" > "$list"
HERDR_STUB_RELOAD=ok
expect_status 0
if grep -q 'plugin install lmilojevicc/herdr-last ' "$log"; then
  fail "herdr-last was reinstalled at the pinned commit"
fi
grep -q 'plugin install lmilojevicc/herdr-splits.nvim --yes --ref 4556fc0e7d4895fd8c86a1727dd9104c39e6e7d4' "$log" \
  || fail "herdr-splits was skipped because the repo name contains that id"
grep -q 'Reloaded Herdr config' "$out" || fail "successful reload was not reported"
[[ $(grep -c '^plugin install ' "$log") -eq 6 ]] || fail "expected the six plugins that were not pinned"

new_home
write_rustc new
body=""
while read -r line; do
  [[ -n $line ]] || continue
  id=$(printf '%s\n' "$line" | awk '{ print $2 }')
  repo=$(printf '%s\n' "$line" | awk '{ print $3 }')
  rev=$(printf '%s\n' "$line" | awk '{ print $4 }')
  [[ -n $body ]] && body+=","
  body+=$(plugin_json "$id" "$rev" "$rev" "${repo#*/}")
done <<< "$(all_pins)"
printf '{"result":{"plugins":[%s]}}\n' "$body" > "$list"
HERDR_STUB_RELOAD=down
expect_status 0
if grep -q '^plugin install ' "$log"; then
  fail "pinned plugins were installed again"
fi

new_home
write_rustc new
body=""
while read -r line; do
  [[ -n $line ]] || continue
  id=$(printf '%s\n' "$line" | awk '{ print $2 }')
  repo=$(printf '%s\n' "$line" | awk '{ print $3 }')
  rev=$(printf '%s\n' "$line" | awk '{ print $4 }')
  if [[ $id == herdr-last ]]; then
    rev=0000000000000000000000000000000000000000
  fi
  [[ -n $body ]] && body+=","
  body+=$(plugin_json "$id" "$rev" "$rev" "${repo#*/}")
done <<< "$(all_pins)"
printf '{"result":{"plugins":[%s]}}\n' "$body" > "$list"
HERDR_STUB_RELOAD=down
expect_status 0
expect_installs "install_plugin herdr-last lmilojevicc/herdr-last f2b19df23464cc4662d917d77410fea05480f102"
grep -q 'updating herdr-last' "$out" || fail "revision drift was not reported"

new_home
write_rustc old
write_rustup
empty_list
HERDR_STUB_RELOAD=down
expect_status 0
grep -q 'rustup toolchain install stable --profile minimal --no-self-update' "$log" \
  || fail "old rustc did not install stable"
grep -q 'Using rustc 1.100.0' "$out" || fail "stable toolchain was not selected"
[[ $(grep -c '^plugin install ' "$log") -eq 7 ]] || fail "old rustc stopped plugin installs"

new_home
write_curl_installer
empty_list
HERDR_STUB_RELOAD=down
expect_status 0
grep -q 'Using rustc 1.100.0' "$out" || fail "rustup installer did not provide rustc"
[[ $(grep -c '^plugin install ' "$log") -eq 7 ]] || fail "missing rust stopped plugin installs"

new_home
write_rustc new
empty_list
HERDR_STUB_RELOAD=down
HERDR_STUB_FAIL_REVIVE=1
expect_status 1
grep -q 'Failed to install cantona.herdr-revive' "$err" || fail "revive failure was not reported"
grep -q 'plugin install yuk1ty/herdr-spreader --yes --ref 1e2d1b082e6436a280594da15eecf228b17f45b5' "$log" \
  || fail "a later plugin was skipped after revive failed"
HERDR_STUB_FAIL_REVIVE=

new_home
write_rustc new
empty_list
HERDR_STUB_LIST_FAIL=1
expect_status 1
if grep -q '^plugin install ' "$log"; then
  fail "install continued after plugin list failed"
fi
grep -q 'herdr plugin list failed' "$err" || fail "plugin list failure was not reported"
HERDR_STUB_LIST_FAIL=

new_home
write_rustc new
body=""
while read -r line; do
  [[ -n $line ]] || continue
  id=$(printf '%s\n' "$line" | awk '{ print $2 }')
  repo=$(printf '%s\n' "$line" | awk '{ print $3 }')
  rev=$(printf '%s\n' "$line" | awk '{ print $4 }')
  [[ -n $body ]] && body+=","
  body+=$(plugin_json "$id" "$rev" "$rev" "${repo#*/}")
done <<< "$(all_pins)"
printf '{"result":{"plugins":[%s]}}\n' "$body" > "$list"
HERDR_STUB_RELOAD=bad
expect_status 1
grep -q 'reload_failed' "$err" || fail "reload error was swallowed"

printf 'herdr setup tests ok\n'
