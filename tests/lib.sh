# Minimal plain-bash test harness. No external deps.
SWT_TESTS_RUN=0
SWT_TESTS_FAIL=0

_swt_report() { # status msg
  SWT_TESTS_RUN=$((SWT_TESTS_RUN+1))
  if [[ "$1" == ok ]]; then
    printf '  ok   %s\n' "$2"
  else
    SWT_TESTS_FAIL=$((SWT_TESTS_FAIL+1))
    printf '  FAIL %s\n' "$2"
  fi
}

skip_test() { # msg
  SWT_TESTS_RUN=$((SWT_TESTS_RUN+1))
  printf '  skip %s\n' "$1"
}

assert_eq() { # expected actual [msg]
  local e="$1" a="$2" m="${3:-}"
  if [[ "$e" == "$a" ]]; then _swt_report ok "${m:-eq} ['$a']"
  else _swt_report fail "${m:-eq} expected='$e' actual='$a'"; fi
}

assert_contains() { # haystack needle [msg]
  local h="$1" n="$2" m="${3:-}"
  if [[ "$h" == *"$n"* ]]; then _swt_report ok "${m:-contains} ['$n']"
  else _swt_report fail "${m:-contains} '$n' not in '$h'"; fi
}

assert_status() { # expected_code cmd...
  local exp="$1"; shift
  local code=0
  "$@" >/dev/null 2>&1 || code=$?
  if [[ "$code" == "$exp" ]]; then _swt_report ok "status $exp: $*"
  else _swt_report fail "status expected=$exp actual=$code: $*"; fi
}
