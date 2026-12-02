#!/bin/zsh
# Talk Zero · 톡제로 — macOS built-in tools only.

KTC_CATALOG="${${(%):-%x}:A:h}/PatchCatalog.plist"
KTC_BACKUP_ROOT="$HOME/Library/Application Support/Talk Zero/Backups"
KTC_STAGE=''
KTC_WAS_RUNNING=0

ktc_error() { print -u2 -r -- "$*"; }
ktc_hash() { /usr/bin/shasum -a 256 "$1" | /usr/bin/cut -d ' ' -f 1; }
ktc_target_hash() { if [[ ! -e "$KTC_TARGET" && ! -L "$KTC_TARGET" ]]; then print missing; else ktc_hash "$KTC_TARGET"; fi; }
ktc_catalog_value() { /usr/libexec/PlistBuddy -c "Print :$KTC_BUILD:$1" "$KTC_CATALOG" 2>/dev/null; }
ktc_select_profile() {
  [[ "$KTC_BUILD" == <-> && "$(ktc_catalog_value Version)" == "$KTC_VERSION" && -n "$KTC_VERSION" ]] || return 1
  KTC_CONSTRAINT_OFFSET=$(ktc_catalog_value ConstraintOffset) || return 1
  KTC_ORIGINAL_SHA=$(ktc_catalog_value OriginalSHA256) || return 1
  KTC_PATCHED_SHA=$(ktc_catalog_value PatchedSHA256) || return 1
  [[ "$KTC_CONSTRAINT_OFFSET" == <-> && "$KTC_ORIGINAL_SHA" =~ '^[a-f0-9]{64}$' && "$KTC_PATCHED_SHA" =~ '^[a-f0-9]{64}$' ]]
}
ktc_valid_backup() {
  KTC_BACKUP="$KTC_BACKUP_ROOT/$KTC_ORIGINAL_SHA/FSMainViewController.nib"
  [[ -f "$KTC_BACKUP" && ! -L "$KTC_BACKUP" && "$(ktc_hash "$KTC_BACKUP")" == "$KTC_ORIGINAL_SHA" ]]
}
ktc_known_partial() {
  [[ "$(/usr/bin/stat -f '%z' "$KTC_TARGET")" == "$(/usr/bin/stat -f '%z' "$KTC_BACKUP")" ]] || return 1
  local differences
  differences=$(/usr/bin/cmp -l "$KTC_TARGET" "$KTC_BACKUP" 2>/dev/null)
  [[ -n "$differences" ]] || return 1
  print -r -- "$differences" | /usr/bin/awk -v position="$((KTC_CONSTRAINT_OFFSET + 1))" '
    $1 == position && $2 == 10 && $3 == 23 { next }
    ($1 == position + 6 || $1 == position + 9) && $2 == 3 && $3 == 4 { next }
    { bad = 1 }
    END { exit bad ? 1 : 0 }
  '
}
ktc_cleanup() { [[ -z "$KTC_STAGE" ]] || /bin/rm -rf -- "$KTC_STAGE"; }

ktc_inspect() {
  local requested="$1" identity supported=0
  KTC_APP="${requested:A}"
  KTC_INFO="$KTC_APP/Contents/Info.plist"
  KTC_TARGET="$KTC_APP/Contents/Resources/FSMainViewController.nib"
  [[ "$KTC_APP" == *.app && -f "$KTC_INFO" ]] || { ktc_error '카카오톡 앱을 찾지 못했습니다.'; return 1; }
  identity=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$KTC_INFO" 2>/dev/null)
  [[ "$identity" == com.kakao.KakaoTalkMac ]] || { ktc_error '선택한 앱이 카카오톡이 아닙니다.'; return 1; }
  [[ ! -L "$KTC_APP/Contents" && ! -L "${KTC_TARGET:h}" ]] || { ktc_error '지원하지 않는 앱 내부 경로입니다.'; return 1; }
  KTC_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$KTC_INFO" 2>/dev/null) || return 1
  KTC_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$KTC_INFO" 2>/dev/null) || return 1
  KTC_INFO_SHA=$(ktc_hash "$KTC_INFO") || return 1
  if ktc_select_profile; then supported=1; fi
  if [[ ! -e "$KTC_TARGET" && ! -L "$KTC_TARGET" && ! -L "${KTC_TARGET:h}" && -d "${KTC_TARGET:h}" \
        && "$supported" == 1 ]] && ktc_valid_backup; then
    KTC_CURRENT_SHA=missing; KTC_STATE=recoverable
    return 0
  fi
  [[ -f "$KTC_TARGET" && ! -L "$KTC_TARGET" && ! -L "${KTC_TARGET:h}" ]] || {
    ktc_error '화면 배치 파일이 없거나 검증된 복구 백업이 없습니다.'; return 1
  }
  KTC_CURRENT_SHA=$(ktc_hash "$KTC_TARGET") || return 1
  if [[ "$supported" == 0 ]]; then KTC_STATE=unsupported; return 0; fi
  case "$KTC_CURRENT_SHA" in
    "$KTC_ORIGINAL_SHA") KTC_STATE=original ;;
    "$KTC_PATCHED_SHA") KTC_STATE=patched ;;
    *) KTC_STATE=unsupported ;;
  esac
  if [[ "$KTC_STATE" == unsupported ]] && ktc_valid_backup && ktc_known_partial; then
    KTC_STATE=recoverable
  fi
}

ktc_show_status() {
  print -r -- "카카오톡 $KTC_VERSION ($KTC_BUILD)"
  case "$KTC_STATE" in
    original) print '상태: 적용 전 · 호환되는 화면 배치 파일입니다.' ;;
    patched) print '상태: 하단 공간 정리가 이미 적용되어 있습니다.' ;;
    recoverable) print '상태: 화면 파일이 없습니다. 검증된 백업으로 원본 복구가 가능합니다.' ;;
    unsupported)
      print '상태: 지원하지 않는 버전 또는 화면 배치 파일입니다. 앱은 변경하지 않습니다.'
      print -r -- "파일 SHA-256: $KTC_CURRENT_SHA"
      return 2 ;;
  esac
}

ktc_prepare() {
  local mode="$1" byte_a byte_b offset
  KTC_STAGE=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp/}talk-zero.XXXXXX") || return 1
  /bin/mkdir "$KTC_STAGE/before" "$KTC_STAGE/after" || return 1
  if [[ "$KTC_STATE" == recoverable ]]; then
    [[ "$mode" == restore ]] || { ktc_error '먼저 원본 복구를 선택해 주세요.'; return 1; }
    ktc_valid_backup || { ktc_error '원본 백업 검증에 실패했습니다.'; return 1; }
    if [[ -f "$KTC_TARGET" ]]; then /bin/cp "$KTC_TARGET" "$KTC_STAGE/before/FSMainViewController.nib" || return 1; fi
    /bin/cp "$KTC_BACKUP" "$KTC_STAGE/after/FSMainViewController.nib" || return 1
    KTC_EXPECTED_SHA="$KTC_ORIGINAL_SHA"
    [[ "$(ktc_hash "$KTC_STAGE/after/FSMainViewController.nib")" == "$KTC_EXPECTED_SHA" ]]
    return $?
  fi
  /bin/cp "$KTC_TARGET" "$KTC_STAGE/before/FSMainViewController.nib" || return 1
  /bin/cp "$KTC_TARGET" "$KTC_STAGE/after/FSMainViewController.nib" || return 1
  /bin/chmod u+w "$KTC_STAGE/after/FSMainViewController.nib" || return 1
  [[ "$(ktc_hash "$KTC_STAGE/before/FSMainViewController.nib")" == "$KTC_CURRENT_SHA" ]] || {
    ktc_error '준비 중 앱 파일이 바뀌었습니다. 다시 실행해 주세요.'; return 1
  }
  if [[ "$mode" == apply ]]; then
    byte_a='\010'; byte_b='\003'; KTC_EXPECTED_SHA="$KTC_PATCHED_SHA"
  else
    byte_a='\023'; byte_b='\004'; KTC_EXPECTED_SHA="$KTC_ORIGINAL_SHA"
  fi
  # Constraint 273: root.bottom = separator.top (original: ad.bottom).
  /usr/bin/printf '%b' "$byte_a" | /bin/dd of="$KTC_STAGE/after/FSMainViewController.nib" bs=1 seek="$KTC_CONSTRAINT_OFFSET" conv=notrunc 2>/dev/null || return 1
  for offset in "$((KTC_CONSTRAINT_OFFSET + 6))" "$((KTC_CONSTRAINT_OFFSET + 9))"; do
    /usr/bin/printf '%b' "$byte_b" | /bin/dd of="$KTC_STAGE/after/FSMainViewController.nib" bs=1 seek="$offset" conv=notrunc 2>/dev/null || return 1
  done
  [[ "$(ktc_hash "$KTC_STAGE/after/FSMainViewController.nib")" == "$KTC_EXPECTED_SHA" ]] || {
    ktc_error '수정본 검증에 실패했습니다. 앱은 변경하지 않았습니다.'; return 1
  }
}

ktc_backup() {
  if [[ "$KTC_STATE" == recoverable ]]; then ktc_valid_backup; return $?; fi
  local original_source="$KTC_STAGE/before/FSMainViewController.nib"
  [[ "$KTC_STATE" == original ]] || original_source="$KTC_STAGE/after/FSMainViewController.nib"
  KTC_BACKUP="$KTC_BACKUP_ROOT/$KTC_ORIGINAL_SHA/FSMainViewController.nib"
  if [[ -e "$KTC_BACKUP" ]]; then
    [[ -f "$KTC_BACKUP" && ! -L "$KTC_BACKUP" && "$(ktc_hash "$KTC_BACKUP")" == "$KTC_ORIGINAL_SHA" ]] || {
      ktc_error "기존 백업을 확인할 수 없습니다: $KTC_BACKUP"; return 1
    }
  else
    /bin/mkdir -p "${KTC_BACKUP:h}" || return 1
    /bin/cp "$original_source" "$KTC_BACKUP" || return 1
    [[ "$(ktc_hash "$KTC_BACKUP")" == "$KTC_ORIGINAL_SHA" ]] || return 1
  fi
}

ktc_is_running() {
  local process_id executable
  for process_id in ${(@f)$(/usr/bin/pgrep -x KakaoTalk 2>/dev/null)}; do
    executable=$(/bin/ps -p "$process_id" -o comm= 2>/dev/null)
    [[ "$executable" == "$KTC_APP/Contents/MacOS/KakaoTalk" ]] && return 0
  done
  return 1
}

ktc_quit_if_running() {
  KTC_WAS_RUNNING=0
  ktc_is_running || return 0
  print '카카오톡을 정상 종료합니다. 다시 로그인해야 할 수 있습니다.'
  /usr/bin/osascript - "$KTC_APP" <<'APPLESCRIPT' >/dev/null
on run argv
  set targetApp to item 1 of argv
  tell application targetApp to quit
end run
APPLESCRIPT
  if [[ $? -ne 0 ]]; then
    ktc_error '카카오톡을 종료하지 못했습니다. 직접 ⌘Q로 종료한 뒤 다시 실행해 주세요.'
    return 1
  fi
  local attempt
  for attempt in {1..50}; do
    if ! ktc_is_running; then KTC_WAS_RUNNING=1; return 0; fi
    /bin/sleep 0.2
  done
  ktc_error '카카오톡이 아직 실행 중입니다. 앱 파일은 변경하지 않았습니다.'
  return 1
}

ktc_reopen() {
  [[ "$KTC_WAS_RUNNING" == 1 || "${1:-0}" == 1 ]] || return 0
  ktc_open_app || {
    ktc_error '카카오톡을 자동으로 열지 못했습니다. 카카오톡을 직접 열어 주세요.'; return 1
  }
}

ktc_open_app() { /usr/bin/open "$KTC_APP"; }

# Access checks can change with macOS app management permission. Keep using the
# ordinary write path for user-owned resources and let the write check diagnose it.
ktc_owner_write() {
  local metadata
  metadata=$(/usr/bin/stat -f '%u:%Sp' "$1") || return 1
  [[ "$metadata" == "$2":??w* ]]
}

ktc_prepare_layout_owner() {
  local user_id=$(/usr/bin/id -u)
  # Missing resources use the existing verified backup recovery path.
  [[ "$KTC_CURRENT_SHA" != missing ]] || return 0
  [[ -f "$KTC_TARGET" && ! -L "$KTC_TARGET" ]] || return 1
  if [[ -w "$KTC_TARGET" ]] || ktc_owner_write "$KTC_TARGET" "$user_id"; then return 0; fi
  if [[ "$KTC_APP" != /Applications/KakaoTalk.app ||
        "$(/usr/bin/stat -f '%u:%g:%OLp:%l' "$KTC_TARGET")" != '0:0:644:1' ]]; then
    ktc_error '현재 사용자가 화면 파일에 쓸 수 없어요. 기본 응용 프로그램 폴더의 카카오톡을 확인해 주세요.'
    return 1
  fi
  ktc_error 'TALK_ZERO_OWNER_CHANGE_REQUIRED: 기본 카카오톡의 화면 파일이 관리자 소유입니다.'
  return 77
}

ktc_app_executable() {
  local writer="${KTC_CATALOG:h}/../../MacOS/TalkZero"
  [[ -x "$writer" ]] || writer="${KTC_CATALOG:h}/../dist/Talk Zero.app/Contents/MacOS/TalkZero"
  [[ -x "$writer" ]] || { ktc_error 'Talk Zero 실행 파일을 찾지 못했습니다.'; return 1; }
  print -r -- "$writer"
}

ktc_replace_verified() {
  local program reference="$KTC_TARGET" operation="${4:-replace}"
  local user_id=$(/usr/bin/id -u)
  program=$(/bin/cat "${KTC_CATALOG:h}/atomic-replace.zsh") || return 1
  [[ -f "$reference" ]] || reference="${KTC_TARGET:h}"
  local -a arguments=("$1" "$KTC_TARGET" "${2:-$KTC_CURRENT_SHA}" "${3:-$KTC_EXPECTED_SHA}" "$KTC_INFO" "$KTC_INFO_SHA")
  if [[ "$operation" == check ]]; then arguments+=(check); fi
  if [[ "$(/usr/bin/stat -f '%u' "$reference")" == "$user_id" ]] &&
      { [[ -w "${KTC_TARGET:h}" ]] || ktc_owner_write "${KTC_TARGET:h}" "$user_id"; }; then
    /bin/zsh -f -c "$program" talk-zero-copy "${arguments[@]}"
    return $?
  fi
  if [[ -f "$KTC_TARGET" && ! -L "$KTC_TARGET" ]] &&
      { [[ -w "$KTC_TARGET" ]] || ktc_owner_write "$KTC_TARGET" "$user_id"; }; then
    local writer
    writer=$(ktc_app_executable) || return 1
    "$writer" --write-layout "${arguments[@]}"
    return $?
  fi
  # A permissions check must never open an administrator prompt.
  [[ "$operation" != check ]] || return 77
  if [[ "${arguments[3]}" != missing ]]; then
    ktc_error '화면 파일의 쓰기 권한이 바뀌었습니다. 설치 상태를 다시 확인해 주세요.'
    return 1
  fi
  /usr/bin/osascript "${KTC_CATALOG:h}/administrator-replace.applescript" "$program" "${arguments[@]}"
}

ktc_change() {
  local mode="$1" dry_run="$2" open_after="$3" written_sha recovery_source recovery_sha
  if [[ "$KTC_STATE" == unsupported ]]; then ktc_show_status; return 2; fi
  if [[ "$mode" == check-permissions ]]; then
    if [[ "$dry_run" == 1 ]]; then
      ktc_prepare restore || return 1
      print '수정본 검증 완료. 권한 요청·파일 교체는 하지 않았습니다.'
      return 0
    fi
    ktc_prepare_layout_owner || return $?
    if [[ "$KTC_STATE" == recoverable ]]; then
      ktc_replace_verified "$KTC_BACKUP" "$KTC_CURRENT_SHA" "$KTC_ORIGINAL_SHA" check
    else
      ktc_replace_verified "$KTC_TARGET" "$KTC_CURRENT_SHA" "$KTC_CURRENT_SHA" check
    fi
    return $?
  fi
  if [[ ( "$mode" == apply && "$KTC_STATE" == patched ) || ( "$mode" == restore && "$KTC_STATE" == original ) ]]; then
    print '이미 요청한 상태입니다. 파일 교체·인증·재시작을 건너뜁니다.'; return 0
  fi
  if [[ "$dry_run" == 0 ]]; then ktc_prepare_layout_owner || return $?; fi
  ktc_prepare "$mode" || return 1
  if [[ "$dry_run" == 1 ]]; then
    print '호환성 및 수정본 검증 완료. 앱 파일 교체·인증·재시작은 하지 않았습니다.'; return 0
  fi
  ktc_backup || { ktc_error '원본 백업에 실패했습니다. 앱은 변경하지 않았습니다.'; return 1; }
  ktc_quit_if_running || return 1
  if [[ "$(ktc_target_hash)" != "$KTC_CURRENT_SHA" || "$(ktc_hash "$KTC_INFO")" != "$KTC_INFO_SHA" ]]; then
    ktc_error '진행 중 앱이 변경되었습니다. 파일을 교체하지 않습니다.'
    ktc_reopen; return 1
  fi
  print '화면 파일을 검증하며 수정합니다. macOS가 요청할 때만 인증해 주세요.'
  ktc_replace_verified "$KTC_STAGE/after/FSMainViewController.nib" 2>"$KTC_STAGE/copy-error.txt"
  written_sha=$(ktc_target_hash 2>/dev/null)
  if [[ "$(<"$KTC_STAGE/copy-error.txt")" == *TALK_ZERO_CONCURRENT_CHANGE* ]]; then
    /bin/cat "$KTC_STAGE/copy-error.txt" >&2
    ktc_error '인증 중 바뀐 화면 파일을 보존하기 위해 자동 복구를 중단했습니다. 설치 상태를 다시 확인해 주세요.'
    return 1
  fi
  if [[ "$written_sha" != "$KTC_EXPECTED_SHA" ]]; then
    [[ ! -s "$KTC_STAGE/copy-error.txt" ]] || /bin/cat "$KTC_STAGE/copy-error.txt" >&2
    if [[ "$written_sha" == "$KTC_CURRENT_SHA" ]]; then
      ktc_error '파일 교체가 완료되지 않았습니다. 기존 상태는 유지됩니다.'
      ktc_error '인증이 취소되거나 실패했다면 다시 시도를 눌러 인증해 주세요.'
    elif [[ "$(ktc_hash "$KTC_INFO")" == "$KTC_INFO_SHA" ]] && ktc_valid_backup \
      && { [[ "$written_sha" == missing ]] || ktc_known_partial; }; then
      recovery_source="$KTC_STAGE/before/FSMainViewController.nib"
      recovery_sha="$KTC_CURRENT_SHA"
      if [[ "$recovery_sha" != "$KTC_ORIGINAL_SHA" && "$recovery_sha" != "$KTC_PATCHED_SHA" ]]; then
        recovery_source="$KTC_BACKUP"
        recovery_sha="$KTC_ORIGINAL_SHA"
      fi
      ktc_error '교체 후 검증에 실패해 검증된 화면 파일로 복구합니다. 이때 추가 인증이 필요할 수 있습니다.'
      ktc_replace_verified "$recovery_source" "$written_sha" "$recovery_sha" || true
      if [[ "$(ktc_target_hash 2>/dev/null)" != "$recovery_sha" ]]; then
        ktc_error "자동 복구에 실패했습니다. 원본 백업: $KTC_BACKUP"
        return 1
      fi
      ktc_error '검증된 화면 파일로 복구했습니다.'
    else
      ktc_error "앱 파일이 변경되었거나 안전한 복구 상태가 아니어서 추가 교체를 중단했습니다. 원본 백업: $KTC_BACKUP"
      return 1
    fi
    written_sha=$(ktc_target_hash 2>/dev/null)
    if [[ "$written_sha" == "$KTC_ORIGINAL_SHA" || "$written_sha" == "$KTC_PATCHED_SHA" ]]; then ktc_reopen; fi
    return 1
  fi
  if [[ "$mode" == apply ]]; then print '완료: 수정된 화면 파일을 확인했습니다.'
  else print '완료: 원래 화면 배치로 복구했습니다.'; fi
  if [[ "$open_after" == 1 || "$KTC_WAS_RUNNING" == 1 ]]; then
    ktc_reopen "$open_after"
  else
    print '카카오톡을 열면 반영됩니다.'
  fi
}

ktc_main() {
  setopt LOCAL_OPTIONS PIPE_FAIL
  local mode='' app_path='' dry_run=0 open_after=0 interactive=0 choice result_code=0
  while (( $# )); do
    case "$1" in
      --apply|--restore|--status|--check-permissions)
        [[ -z "$mode" ]] || { ktc_error '작업은 하나만 선택해 주세요.'; return 2; }
        mode="${1#--}" ;;
      --dry-run) dry_run=1 ;;
      --open-after) open_after=1 ;;
      --app)
        (( $# >= 2 )) || { ktc_error '--app 뒤에 앱 경로가 필요합니다.'; return 2; }
        app_path="$2"; shift ;;
      --help|-h)
        print '사용법: patch-layout.zsh [--apply | --restore | --status | --check-permissions] [--dry-run] [--app 앱경로]'
        print '옵션 없이 실행하면 메뉴가 표시됩니다. --dry-run은 적용·원복을 파일 교체 없이 검증합니다.'
        return 0 ;;
      *) ktc_error "알 수 없는 옵션: $1"; return 2 ;;
    esac
    shift
  done
  [[ "$(/usr/bin/uname -s)" == Darwin ]] || { ktc_error 'macOS에서 실행해 주세요.'; return 1; }
  [[ "$(/usr/bin/id -u)" != 0 ]] || { ktc_error 'sudo 없이 일반 사용자로 실행해 주세요.'; return 1; }
  if [[ -z "$app_path" ]]; then
    if [[ -d /Applications/KakaoTalk.app && -d "$HOME/Applications/KakaoTalk.app" ]]; then
      ktc_error '카카오톡이 두 곳에 있습니다. --app 옵션으로 수정할 앱을 지정해 주세요.'; return 1
    elif [[ -d /Applications/KakaoTalk.app ]]; then app_path=/Applications/KakaoTalk.app
    elif [[ -d "$HOME/Applications/KakaoTalk.app" ]]; then app_path="$HOME/Applications/KakaoTalk.app"
    else ktc_error '응용 프로그램 폴더에서 카카오톡을 찾지 못했습니다. --app 옵션으로 지정할 수 있습니다.'; return 1
    fi
  fi
  ktc_inspect "$app_path" || return 1
  if [[ -z "$mode" ]]; then
    [[ -t 0 ]] || { ktc_error '--apply, --restore 또는 --status를 지정해 주세요.'; return 2; }
    interactive=1
    print '\nTalk Zero · 톡제로\n'
    ktc_show_status
    print '\n앱 리소스를 수정합니다. 실행 문제가 생기면 2번으로 원복하세요.'
    print '1  적용\n2  원복\n3  상태 확인\n0  종료\n'
    read -r 'choice?번호: '
    case "$choice" in 1) mode=apply;; 2) mode=restore;; 3) mode=status;; 0|'') return 0;; *) ktc_error '0~3 중 선택해 주세요.'; return 2;; esac
  fi
  if [[ "$mode" == status ]]; then ktc_show_status; result_code=$?
  else ktc_change "$mode" "$dry_run" "$open_after"; result_code=$?
  fi
  if [[ "$interactive" == 1 ]]; then print ''; read -r 'choice?Enter를 누르면 종료합니다. '; fi
  return "$result_code"
}

# Sourcing exposes functions for isolated tests; ordinary execution runs the tool.
if [[ "$ZSH_EVAL_CONTEXT" == toplevel ]]; then
  trap ktc_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  ktc_main "$@"
  exit $?
fi
