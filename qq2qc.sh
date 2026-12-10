#!/bin/bash
# QQ2QC: 把 macOS 上 App Store 版 QQ 改名为 QC（显示名 + 可执行文件名），重新签名后仍可正常运行。
# https://github.com/cmtheit/QQ2QC
set -euo pipefail

NAME=QC
SRC=/Applications/QQ.app
BUNDLE_ID=com.tencent.qq
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

SELF=$0
[ -f "$SELF" ] || SELF=qq2qc.sh  # 通过 curl | bash 运行时 $0 是 bash

usage() {
  cat <<EOF
用法：
  sudo $SELF [install]   转换：QQ.app -> QC.app（默认）
  sudo $SELF restore     还原为原版 QQ.app
       $SELF status      查看当前状态

选项：
  -n NAME   新名字（默认 QC）
  -a PATH   原版 QQ.app 的路径（默认 /Applications/QQ.app）
  -h        显示帮助
EOF
  exit "${1:-0}"
}

die()  { echo "错误：$*" >&2; exit 1; }
info() { echo "==> $*"; }

plist_get() { plutil -extract "$1" raw -o - "$2" 2>/dev/null; }

check_not_running() {
  if pgrep -f "^($SRC|$DST)/Contents/MacOS/" >/dev/null; then
    die "请先退出 QQ/$NAME 再运行"
  fi
}

# 导出 entitlements（XML），并去掉自签名用不了的受限项
export_entitlements() {
  local app=$1 out=$2 key
  codesign -d --entitlements - --xml "$app" >"$out" 2>/dev/null ||
    codesign -d --entitlements :- "$app" >"$out" 2>/dev/null || true
  [ -s "$out" ] || return 0
  for key in $(plutil -convert json -o - "$out" 2>/dev/null |
    grep -oE '"(com\.apple\.application-identifier|com\.apple\.developer\.[^"]*|keychain-access-groups)"' |
    tr -d '"'); do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$out" >/dev/null
    echo "    去掉受限 entitlement：$key"
  done
}

# 把 InfoPlist.strings 里的 CFBundleName / CFBundleDisplayName 改成 $NAME
set_localized_name() {
  local f=$1 key utf16=no
  case "$(head -c 6 "$f")" in
    bplist | '<?xml')
      plutil -replace CFBundleName -string "$NAME" "$f"
      plutil -replace CFBundleDisplayName -string "$NAME" "$f"
      return
      ;;
  esac
  # 文本（OpenStep）格式：plutil 写不回去，用 sed
  if file -b "$f" | grep 'UTF-16' >/dev/null; then
    utf16=yes
    iconv -f UTF-16 -t UTF-8 "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  fi
  for key in CFBundleName CFBundleDisplayName; do
    if grep -qE "^[[:space:]]*\"?$key\"?[[:space:]]*=" "$f"; then
      sed -i '' -E "s/^([[:space:]]*\"?$key\"?[[:space:]]*=[[:space:]]*)\"[^\"]*\"/\1\"$NAME\"/" "$f"
    else
      printf '\n"%s" = "%s";\n' "$key" "$NAME" >>"$f"
    fi
  done
  if [ "$utf16" = yes ]; then
    iconv -f UTF-8 -t UTF-16 "$f" >"$f.tmp" && mv "$f.tmp" "$f"
  fi
}

cmd_install() {
  [ -d "$SRC" ] || die "找不到 ${SRC}（如果已经转换过，可以用 status 查看）"
  [ ! -e "$DST" ] || die "$DST 已存在"
  [ ! -e "$BACKUP" ] || die "备份 $BACKUP 已存在，看起来已经转换过；如需重做请先 restore"
  [ -w "$APPS_DIR" ] || die "没有 $APPS_DIR 的写权限，请用 sudo 运行"
  [ "$(plist_get CFBundleIdentifier "$SRC/Contents/Info.plist")" = "$BUNDLE_ID" ] ||
    die "$SRC 不是 QQ（${BUNDLE_ID}）"
  check_not_running

  local exe
  exe=$(plist_get CFBundleExecutable "$SRC/Contents/Info.plist")
  [ "$exe" != "$NAME" ] || die "新名字和原可执行文件名相同"

  info "校验原版签名"
  codesign --verify --strict "$SRC" 2>/dev/null ||
    die "$SRC 的签名无效（可能被改过），请从 App Store 重新安装 QQ 后再试"

  STAGE=$(mktemp -d "$APPS_DIR/.qq2qc-staging.XXXXXX")
  trap 'rc=$?; rm -rf "$STAGE"; exit $rc' EXIT
  local app="$STAGE/$NAME.app"

  info "复制到临时目录"
  ditto "$SRC" "$app"

  info "导出原版 entitlements"
  export_entitlements "$SRC" "$STAGE/entitlements.plist"

  info "改名：显示名、可执行文件 -> $NAME"
  # Info.plist 里的 CFBundleName 不能改：Electron 用它拼出 "<CFBundleName> Helper.app" 来找子进程，
  # 改了会因为找不到 Helper 而启动即崩溃。菜单栏等处显示的名字来自下面的 InfoPlist.strings。
  plutil -replace CFBundleDisplayName -string "$NAME" "$app/Contents/Info.plist"
  plutil -replace CFBundleExecutable -string "$NAME" "$app/Contents/Info.plist"
  mv "$app/Contents/MacOS/$exe" "$app/Contents/MacOS/$NAME"
  local f
  for f in "$app"/Contents/Resources/*.lproj/InfoPlist.strings; do
    if [ -f "$f" ]; then set_localized_name "$f"; fi
  done

  # App 沙盒启动时 secinitd 会校验签名，Info.plist 一改就会被拒（-67030），所以必须重签。
  # 只重签最外层：内部的 Helper、框架没有改动，保留原签名。
  info "重新签名（ad-hoc）"
  local sign_args=(--force --sign -)
  if codesign -dv "$SRC" 2>&1 | grep '^CodeDirectory.*flags=.*runtime' >/dev/null; then
    sign_args+=(--options runtime)
  fi
  if [ -s "$STAGE/entitlements.plist" ]; then
    sign_args+=(--entitlements "$STAGE/entitlements.plist")
  fi
  codesign "${sign_args[@]}" "$app" 2>"$STAGE/codesign.log" ||
    die "重签名失败：$(cat "$STAGE/codesign.log")"
  codesign --verify --deep --strict "$app" || die "重签名后校验失败"

  info "安装：原版移到 ${BACKUP}，新版放到 $DST"
  mv "$SRC" "$BACKUP"
  if ! mv "$app" "$DST"; then
    mv "$BACKUP" "$SRC"
    die "安装失败，已恢复原版"
  fi
  "$LSREGISTER" -f "$DST" || true

  info "完成：$DST"
  echo "    首次启动如果提示与之前打开的版本不同，选择打开即可。"
  echo "    还原：sudo $SELF restore"
}

cmd_restore() {
  [ -d "$BACKUP" ] || die "没有找到备份 ${BACKUP}，可以直接从 App Store 重新安装 QQ"
  [ ! -e "$SRC" ] || die "$SRC 已存在"
  [ -w "$APPS_DIR" ] || die "没有 $APPS_DIR 的写权限，请用 sudo 运行"
  check_not_running

  if [ -d "$DST" ]; then
    # 只删 QQ2QC 生成的东西：同一个 bundle ID 且是 ad-hoc 签名
    [ "$(plist_get CFBundleIdentifier "$DST/Contents/Info.plist")" = "$BUNDLE_ID" ] &&
      codesign -dv "$DST" 2>&1 | grep '^Signature=adhoc' >/dev/null ||
      die "$DST 看起来不是 QQ2QC 生成的，未删除"
    info "删除 $DST"
    rm -rf "$DST"
  fi

  info "还原 $SRC"
  mv "$BACKUP" "$SRC"
  "$LSREGISTER" -f "$SRC" || true
  if codesign --verify --strict "$SRC" 2>/dev/null; then
    info "已还原，签名有效"
  else
    echo "警告：$SRC 签名校验失败，建议从 App Store 重新安装" >&2
  fi
}

cmd_status() {
  local p sig
  for p in "$SRC" "$DST" "$BACKUP"; do
    if [ -d "$p" ]; then
      sig=$(codesign -dvv "$p" 2>&1 | grep -E '^(Signature=adhoc|Authority=)' | head -1 || true)
      echo "存在    $p  ${sig:-未签名}"
    else
      echo "不存在  $p"
    fi
  done
}

[ "$(uname -s)" = Darwin ] || die "只支持 macOS"

CMD=install
while [ $# -gt 0 ]; do
  case "$1" in
    install | restore | status) CMD=$1 ;;
    -n) [ $# -ge 2 ] || usage 1 >&2; NAME=$2; shift ;;
    -a) [ $# -ge 2 ] || usage 1 >&2; SRC=$2; shift ;;
    -h | --help) usage 0 ;;
    *) usage 1 >&2 ;;
  esac
  shift
done

[[ $NAME =~ ^[A-Za-z0-9._-]+$ ]] || die "名字只能包含字母、数字和 . _ -"
SRC=${SRC%/}
APPS_DIR=$(dirname "$SRC")
DST="$APPS_DIR/$NAME.app"
# 备份放在同目录（同一卷，mv 是瞬时的）；隐藏且不以 .app 结尾，Spotlight 和 LaunchServices 都不会把它当成应用
BACKUP="$APPS_DIR/.$(basename "$SRC").qq2qc-backup"

"cmd_$CMD"
