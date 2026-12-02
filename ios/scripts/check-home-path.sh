#!/usr/bin/env bash
# Checks build output for the builder's home folder or user name, which must never ship.
#   ./check-home-path.sh PATH...
# For every regular file under each PATH (a file or a folder), counts the `strings -a` lines that
# contain "/Users/" (any home folder on macOS), $HOME ignoring case, or $USER ignoring case as a word
# of its own (not inside a longer run of letters and digits, so a short name such as "li" does not
# match "lib"). "/Users/" is matched
# as written: macOS tools record it with a capital U, and the jre ships an upstream comment with
# "file:///users/auser/" that a case-blind match would flag on every build. `strings` skips a
# Mach-O file's symbol string table, where a debug map names object files by path, so a file
# `strings` finds clean is also searched byte for byte; its count is then the number of matching
# newline-separated chunks. Prints "count path" for each file with hits and never the matching
# strings themselves.
# Exit status: 0 no hits, 1 hits, 2 usage, a missing path, or a folder that could not be fully listed.
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: check-home-path.sh PATH..." >&2; exit 2; }
user="${USER:-$(id -un)}"
home="${HOME:-$(eval echo "~$user")}"
[ -n "$user" ] && [ -n "$home" ] || { echo "check-home-path: no user name or home folder to look for" >&2; exit 2; }
home_lower="$(printf '%s' "$home" | tr '[:upper:]' '[:lower:]')"
user_lower="$(printf '%s' "$user" | tr '[:upper:]' '[:lower:]')"
# The user name as an extended regex, between characters that are not letters or digits.
user_regex="(^|[^[:alnum:]])$(printf '%s' "$user" | sed 's/[][\\.*^$+?(){}|/]/\\&/g')([^[:alnum:]]|\$)"
list="$(mktemp)"
trap 'rm -f "$list"' EXIT
files=0
hits=0
for root in "$@"; do
  [ -e "$root" ] || { echo "check-home-path: $root does not exist" >&2; exit 2; }
  # Listed before the loop, so a folder find cannot read fails the check instead of going unchecked.
  find "$root" -type f -print0 | sort -z > "$list" || { echo "check-home-path: could not list every file under $root" >&2; exit 2; }
  while IFS= read -r -d '' file; do
    files=$((files + 1))
    count="$(strings -a "$file" | awk -v home="$home_lower" -v user="$user_lower" '
      # True when w occurs in s with no letter or digit right before or after it.
      function word(s, w,    at, i, before, after) {
        at = 0
        while ((i = index(substr(s, at + 1), w)) > 0) {
          at += i
          before = at > 1 ? substr(s, at - 1, 1) : ""
          after = substr(s, at + length(w), 1)
          if (before !~ /[[:alnum:]]/ && after !~ /[[:alnum:]]/) return 1
        }
        return 0
      }
      index($0, "/Users/") || index(tolower($0), home) || word(tolower($0), user) { n++ }
      END { print n + 0 }')"
    if [ "$count" -eq 0 ]; then
      exact="$(LC_ALL=C grep -a -c -F -e "/Users/" -- "$file" || true)"
      home_hits="$(LC_ALL=C grep -a -c -i -F -e "$home" -- "$file" || true)"
      user_hits="$(LC_ALL=C grep -a -c -i -E -e "$user_regex" -- "$file" || true)"
      count=$((exact + home_hits + user_hits))
    fi
    if [ "$count" -gt 0 ]; then
      echo "$count $file"
      hits=$((hits + 1))
    fi
  done < "$list"
done
echo "check-home-path: $files files checked, $hits with hits" >&2
[ "$hits" -eq 0 ]
