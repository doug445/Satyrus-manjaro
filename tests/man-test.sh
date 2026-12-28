#!/bin/bash
#
# Satyrus-manjaro — safe pacman/AUR updates on Manjaro
# https://github.com/doug445/Satyrus-manjaro
#
# Copyright (c) 2026 William MacKinnon <spilled-bowline0j@icloud.com>
# SPDX-License-Identifier: MIT
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
# ============================================================================
# man-test.sh — the man pages: complete, readable, true to the options and
# variables the commands take, and installed.
#
# What it proves:
#   1. every command in bin/ has one page, and every page has a subject
#   2. groff has nothing to say about a page, whatis can read its NAME line,
#      and the pages of ours it refers to exist
#   3. a page names every option its command accepts, and every variable in the
#      "Env:" list of its header. deploy.sh is in satyrus-manjaro(7)
#   4. --help prints the header and nothing else, for every command, and runs
#      neither yay nor pacman
#   5. deploy.sh puts every page in place, does not touch it a second time, and
#      keeps the backup of a changed one out of the man directory
#   6. the drift audit covers the pages
#
# No root, no network: it installs into a temporary directory.
# Requires: groff, lexgrog (man-db).
# ============================================================================

set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
HERE=$PWD
PASS=0; FAIL=0
pass() { echo "  PASS: $*"; PASS=$((PASS+1)); }
fail() { echo "  FAIL: $*"; FAIL=$((FAIL+1)); }
for c in groff lexgrog; do
    command -v "$c" >/dev/null || { echo "missing tool: $c (groff, man-db)"; exit 1; }
done
WORK=$(mktemp -d -t satyrus-man-test.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

echo "== 1. one page per command =="
want=$( { echo satyrus-manjaro.7; for f in bin/*; do echo "${f#bin/}.8"; done; } | sort)
have=$(cd man && ls -- * | sort)
if [[ "$want" == "$have" ]]; then pass "$(wc -l <<<"$have") pages, one for each command and an overview"
else fail "missing (<) or without a subject (>):"; diff <(echo "$want") <(echo "$have"); fi

echo "== 2. and 3. each page =="
for p in $have; do
    name=${p%.*}; sec=${p##*.}; bad=""
    src="bin/$name"; [[ "$name" != satyrus-manjaro ]] || src=deploy.sh
    text=$(sed 's/\\f[BIR]//g; s/\\-/-/g; s/\\&//g' "man/$p")
    out=$(groff -man -ww -Tutf8 -z "man/$p" 2>&1) || bad+=" [groff failed]"
    [[ -z "$out" ]] || bad+=" [groff: $out]"
    lexgrog "man/$p" 2>/dev/null | grep -qF "\"$name - " || bad+=" [whatis cannot read NAME]"
    grep -q "^\.TH ${name^^} $sec " <<<"$text" || bad+=" [.TH is not ${name^^} $sec]"
    while IFS= read -r ref; do
        r=${ref%(*}; s=${ref##*(}; s=${s%)}
        if compgen -G "man/$r.[1-9]" >/dev/null && [[ ! -f "man/$r.$s" ]]; then bad+=" [refers to $ref]"; fi
    done < <(grep -oE '[a-z][a-z0-9.-]*\([1-9]\)' <<<"$text" | sort -u)
    # The options are the case labels, the variables the "Env:" list.
    opts=$(grep -vE '^[[:space:]]*#' "$src" \
           | grep -oE '(^[[:space:]]*| in )[-a-z|]*--[a-z][-a-z|]*\)' | grep -oE -- '--[a-z][a-z-]+')
    [[ "$opts" == *--help* ]] || bad+=" [no options found in $src]"
    vars=$(sed -n '/^# Env:/,/^\(#\)\{0,1\}$/p' "$src" | grep -oE '^#   [A-Z_]+' | tr -d '# ')
    for o in $opts $vars; do
        grep -qE -- "(^|[^a-zA-Z_-])$o([^a-zA-Z_-]|\$)" <<<"$text" || bad+=" [does not mention $o]"
    done
    [[ -z "${SHOW_OPTIONS:-}" ]] || echo "    $name:" $opts $vars
    if [[ -z "$bad" ]]; then pass "man/$p"; else fail "man/$p:$bad"; fi
done

echo "== 4. --help =="
mkdir "$WORK/shim"
for c in yay pacman sudo; do
    # shellcheck disable=SC2016 # expanded by the stand-in
    printf '#!/bin/bash\necho "$0 $*" >> "$CALLS"\necho "usage:  pacman {-Q --query} [options]"\n' > "$WORK/shim/$c"
done
chmod +x "$WORK/shim/"*
export CALLS="$WORK/calls"; : > "$CALLS"
for f in bin/*; do
    for o in --help -h; do
        out=$(PATH="$HERE/bin:$WORK/shim:$PATH" bash "$f" "$o" 2>&1 </dev/null); rc=$?
        if (( rc == 0 )) && [[ "$out" == "${f#bin/} — "* && "$out" == *[Uu]sage* && ! -s "$CALLS" ]]; then
            pass "${f#bin/} $o"
        else
            fail "${f#bin/} $o: exit $rc, ran: $(cat "$CALLS"), said: ${out:0:200}"
        fi
        : > "$CALLS"
    done
done

echo "== 5. installing =="
# deploy.sh's own functions, with a sudo that is not one: owners need root.
for fn in stat_mode stat_owner; do eval "$(grep "^$fn() " deploy.sh)"; done
for fn in backup_of install_file install_man_pages; do eval "$(sed -n "/^$fn() {/,/^}/p" deploy.sh)"; done
eval "$(grep '^backup_then_install() ' deploy.sh)"
sudo() {
    local a=()
    case "$1" in
        chown) return 0 ;;
        install) while (( $# )); do case "$1" in -o|-g) shift 2 ;; *) a+=("$1"); shift ;; esac; done; "${a[@]}" ;;
        cp) echo "$4" >> "$WORK/backups" ;;      # /var/backups is root's
        mkdir) [[ "$3" == /var/* ]] || "$@" ;;
        *) "$@" ;;
    esac
}
: > "$WORK/backups"
# shellcheck disable=SC2034 # install_file counts in both
CHANGED=0 UNCHANGED=0
install_man_pages "$WORK/man" >/dev/null; miss=""
for p in $have; do cmp -s "man/$p" "$WORK/man/man${p##*.}/$p" || miss+=" $p"; done
if [[ -z "$miss" ]] && (( CHANGED == $(wc -l <<<"$have") )); then pass "deploy.sh installs every page"
else fail "not installed:$miss"; fi
CHANGED=0; install_man_pages "$WORK/man" >/dev/null
if (( CHANGED == 0 )); then pass "a second run changes none"; else fail "a second run rewrote $CHANGED"; fi
echo old > "$WORK/man/man8/safeup.8"; install_man_pages "$WORK/man" >/dev/null
if grep -q '^/var/backups/satyrus-manjaro/safeup\.8\.bak-' "$WORK/backups" \
   && [[ "$(find "$WORK/man" -type f | wc -l)" == "$(wc -l <<<"$have")" ]] && cmp -s man/safeup.8 "$WORK/man/man8/safeup.8"; then
    pass "a changed page is replaced, and its backup is not left among the pages"
else
    fail "backups: $(cat "$WORK/backups"); $(find "$WORK/man" -type f)"
fi
if grep -qxF 'install_man_pages /usr/local/share/man' deploy.sh; then pass "deploy.sh does so in /usr/local/share/man"
else fail "deploy.sh does not call install_man_pages"; fi

echo "== 6. the drift audit =="
out=$(HOME="$WORK" DBUS_SESSION_BUS_ADDRESS="" bash audit-drift.sh 2>&1; echo "rc=$?")
if [[ ! -e /usr/local/share/man/man8/safeup.8 ]]; then
    miss=""
    for p in $have; do grep -qF "/usr/local/share/man/man${p##*.}/$p" <<<"$out" || miss+=" $p"; done
    if [[ -z "$miss" ]]; then pass "it looks at every page"; else fail "outside the drift audit:$miss"; fi
else
    echo "  SKIP: the pages are installed here, so a matching one is not named"
fi

echo
echo "man-test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
