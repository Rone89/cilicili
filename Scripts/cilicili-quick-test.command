#!/bin/zsh
set -u
SCRIPT_DIR="${0:A:h}"
"$SCRIPT_DIR/run-unit-tests.sh" --quick "$@"
result=$?
if [[ -t 0 ]]; then
  read -r 'reply?按回车关闭窗口...'
fi
exit "$result"
