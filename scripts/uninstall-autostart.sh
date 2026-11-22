#!/bin/zsh
set -euo pipefail

APP_EXECUTABLE="/Applications/GoodBar.app/Contents/MacOS/GoodBar"
LEGACY_EXECUTABLE="/Applications/GoodBar.app/Contents/MacOS/GoodTouchBar"
LABELS=("io.github.yihuirui.goodbar" "io.github.yihuirui.goodtouchbar")
removed=0
for LABEL in "${LABELS[@]}"; do
    AGENT_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
    [[ -e "$AGENT_PATH" || -L "$AGENT_PATH" ]] || continue
    [[ -f "$AGENT_PATH" && ! -L "$AGENT_PATH" ]] || { print -u2 "拒绝非普通启动项文件：$AGENT_PATH"; exit 1; }
    /usr/bin/plutil -lint "$AGENT_PATH" >/dev/null
    FOUND_LABEL=$(/usr/libexec/PlistBuddy -c 'Print :Label' "$AGENT_PATH")
    PROGRAM=$(/usr/libexec/PlistBuddy -c 'Print :ProgramArguments:0' "$AGENT_PATH")
    [[ "$FOUND_LABEL" == "$LABEL" && ( "$PROGRAM" == "$APP_EXECUTABLE" || "$PROGRAM" == "$LEGACY_EXECUTABLE" ) ]] || {
        print -u2 "启动项内容不匹配，未停止服务或删除文件：$AGENT_PATH"
        exit 1
    }
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
    rm "$AGENT_PATH"
    removed=1
done
if (( removed == 0 )); then
    print "GoodBar 启动项不存在"
    exit 0
fi
print "已移除 GoodBar 启动项；用户数据和日志已保留。"
