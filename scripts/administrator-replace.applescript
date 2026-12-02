-- The fixed replacement program is read by Talk Zero before authenticating.
-- Paths and hashes are passed as arguments, never as executable shell text.
on replacementCommand(argv)
  if (count of argv) is not 7 and (count of argv) is not 8 then error "파일 교체 인수가 올바르지 않습니다."
  set command to "/bin/zsh -f -c " & quoted form of (item 1 of argv) & " talk-zero-copy"
  repeat with argumentText in items 2 thru -1 of argv
    set command to command & " " & quoted form of (contents of argumentText)
  end repeat
  return command
end replacementCommand

on run argv
  return do shell script (my replacementCommand(argv)) with administrator privileges
end run
