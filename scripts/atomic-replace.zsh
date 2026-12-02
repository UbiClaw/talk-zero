#!/bin/zsh
# Runs directly for writable apps, or as a fixed program inside macOS authentication.
# Never remove the destination before a complete, verified sibling is ready.
emulate -LR zsh
setopt ERR_EXIT NO_UNSET PIPE_FAIL
(( $# == 6 || $# == 7 )) || exit 64
source_file="$1"
target="$2"
expected_before="$3"
expected_after="$4"
info="$5"
expected_info="$6"
operation="${7:-replace}"
[[ "$operation" == replace || "$operation" == check ]] || exit 64
stage=''
trap '[[ -z "$stage" ]] || /bin/rm -f -- "$stage"' EXIT
fail() { print -u2 -r -- "$1"; exit 1; }
concurrent_change() { fail "TALK_ZERO_CONCURRENT_CHANGE: $1"; }
digest() { /usr/bin/shasum -a 256 "$1" | /usr/bin/cut -d ' ' -f 1; }
[[ -f "$source_file" && ! -L "$source_file" && -f "$info" && ! -L "$info" ]] || fail '원본 또는 앱 정보를 확인하지 못했습니다.'
[[ "${info:t}" == Info.plist && "${info:h:t}" == Contents && "$target" == "${info:h}/Resources/FSMainViewController.nib" ]] || fail '지원하지 않는 복구 경로입니다.'
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$info")" == com.kakao.KakaoTalkMac ]] || fail '카카오톡 앱이 아닙니다.'
verify_destination() {
  [[ -d "${info:h}" && ! -L "${info:h}" && ! -L "$info" && -d "${target:h}" && ! -L "${target:h}" ]] || fail '지원하지 않는 앱 내부 경로입니다.'
  [[ "$(digest "$info")" == "$expected_info" ]] || concurrent_change '인증 중 앱이 변경되었습니다. 다시 확인해 주세요.'
  if [[ "$expected_before" == missing ]]; then
    [[ ! -e "$target" && ! -L "$target" ]] || concurrent_change '복구 중 파일이 바뀌었습니다. 다시 확인해 주세요.'
  else
    [[ -f "$target" && ! -L "$target" && "$(digest "$target")" == "$expected_before" ]] || concurrent_change '인증 중 파일이 변경되었습니다. 다시 확인해 주세요.'
  fi
}
verify_destination
[[ "$(digest "$source_file")" == "$expected_after" ]] || fail '교체할 파일 검증에 실패했습니다.'
if [[ "$operation" == check ]]; then
  [[ -w "${target:h}" ]] || fail '카카오톡 화면 파일의 폴더에 쓸 수 없습니다.'
  print '카카오톡 폴더의 파일 작업 권한을 확인했습니다.'
  exit 0
fi
reference="$target"
[[ -f "$reference" ]] || reference="${target:h}"
owner=$(/usr/bin/stat -f '%u:%g' "$reference")
stage=$(/usr/bin/mktemp "${target:h}/.talk-zero.XXXXXX")
/bin/cat "$source_file" > "$stage"
/bin/chmod 644 "$stage"
if [[ "$EUID" == 0 ]]; then /usr/sbin/chown "$owner" "$stage"; fi
[[ "$(digest "$stage")" == "$expected_after" ]] || fail '복사본 검증에 실패했습니다. 기존 파일을 유지합니다.'
verify_destination
/bin/mv -fh -- "$stage" "$target"
stage=''
