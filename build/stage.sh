#!/usr/bin/env bash
# stage.sh — produce the two-tree bundle under build/R<NN>/ for one Revit major.
#
# Layout produced (RST-033 split):
#   build/R<NN>/addins/{RST.addin, RST.Bootstrap.dll, RST.Bootstrap.pdb}
#       → drops into %AppData%\Autodesk\Revit\Addins\<ver>\
#   build/R<NN>/app/{RST.Engine.dll, RST.UI.dll, RST.Core.dll, Assets/,
#                    *.deps.json, *.pdb}
#       → drops into %AppData%\RST\R<NN>\app\
#   R25 and R26 also carry a complete .NET 10 engine under app/net10/.
#   No third-party DLL (decision #33): CI runs build/check-shipped-dlls.sh
#   on every staged folder.
#
# Usage: build/stage.sh R25|R26|R27 [Release|Debug]
#        build/stage.sh tray [Release|Debug]
#   default config is Release.
#
# The tray target (feature #17, spec #20 §1) publishes RST.Tray.exe ONCE, not
# per Revit year, into build/Tray/ (-> %LocalAppData%\Programs\RST\Tray\):
#   build/Tray/{RST.Tray.exe, RST.Tray.dll, RST.Tray.runtimeconfig.json,
#               RST.Tray.deps.json, RST.UI.dll, RST.Core.dll, *.pdb}
# framework-dependent net8.0-windows (RollForward=Major), win-x64 apphost.
# It is built with the R25 configuration, where RST.UI is net8.0-windows
# too.
#
# RST_VERSION (a.b.c, optional; SC-054) is the release version, passed as
# -p:Version to every target: each RST assembly gets FileVersion a.b.c.0 and
# InformationalVersion a.b.c+<commit> (Directory.Build.props), which the
# session, boot and tray logs and the tray's About page print. Unset or empty
# (a dev or PR build), it is <RstDevVersion>-dev, RstDevVersion read from
# Directory.Build.props (the one value RST.msi's and RST-Setup.exe's fallbacks
# use too). build/check-version-stamp.py then checks the staged binaries
# carry it.

set -euo pipefail

if [ $# -lt 1 ]; then
  echo "usage: $0 R25|R26|R27|tray [Release|Debug]" >&2
  exit 1
fi

MAJOR="$1"
KIND="${2:-Release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEV_VERSION="$(sed -n 's:.*<RstDevVersion>\([0-9][0-9.]*\)</RstDevVersion>.*:\1:p' "$ROOT/Directory.Build.props")"
if [ -z "$DEV_VERSION" ]; then echo "no <RstDevVersion> in Directory.Build.props" >&2; exit 2; fi
VERSION="${RST_VERSION:-$DEV_VERSION-dev}"

# ---- tray target: one build for every Revit year.
if [ "$MAJOR" = "tray" ]; then
  OUT="$ROOT/build/Tray"
  echo "==> dotnet publish RST.Tray -c \"$KIND R25\" (version $VERSION)"
  rm -rf "$OUT"
  dotnet publish "$ROOT/src/RST.Tray/RST.Tray.csproj" -c "$KIND R25" \
    -r win-x64 --self-contained false -p:Version="$VERSION" \
    -o "$OUT" --nologo -v minimal
  # RST.UI's add-in lookup (a Builder asset) rides along as content; the
  # tray never reads it.
  rm -rf "$OUT/Assets"
  for f in RST.Tray.exe RST.Tray.dll RST.Tray.runtimeconfig.json RST.UI.dll RST.Core.dll; do
    if [ ! -f "$OUT/$f" ]; then echo "tray publish is missing $f" >&2; exit 2; fi
  done
  grep -q '"rollForward": "Major"' "$OUT/RST.Tray.runtimeconfig.json" \
    || { echo "RST.Tray.runtimeconfig.json lacks rollForward Major" >&2; exit 2; }
  echo "==> version stamp ($VERSION)"
  python3 "$ROOT/build/check-version-stamp.py" "$VERSION" \
    "$OUT/RST.Tray.exe" "$OUT/RST.Tray.dll" "$OUT/RST.UI.dll" "$OUT/RST.Core.dll"
  echo "==> staged:"
  ( cd "$ROOT/build" && find Tray -type f | sort | sed 's/^/    /' )
  echo "==> done"
  exit 0
fi

CONFIG="$KIND $MAJOR"

case "$MAJOR" in
  R25|R26) TFM="net8.0-windows" ;;
  R27)     TFM="net10.0-windows" ;;
  *)       echo "unknown target: $MAJOR (expected R25|R26|R27|tray)" >&2; exit 1 ;;
esac
ENGINE_BIN="$ROOT/src/RST.Engine/bin/$CONFIG/$TFM"
BOOT_BIN="$ROOT/src/RST.Bootstrap/bin/$CONFIG/$TFM"
ADDIN_SRC="$ROOT/src/RST.Bootstrap/RST.addin"
OUT="$ROOT/build/$MAJOR"

echo "==> dotnet build -c \"$CONFIG\" (version $VERSION)"
dotnet build "$ROOT/RST-C.sln" -c "$CONFIG" -p:Version="$VERSION" --nologo -v minimal

if [ ! -d "$ENGINE_BIN" ] || [ ! -d "$BOOT_BIN" ]; then
  echo "expected bin dirs missing after build:" >&2
  echo "  engine: $ENGINE_BIN" >&2
  echo "  boot:   $BOOT_BIN" >&2
  exit 2
fi

echo "==> staging $OUT"
rm -rf "$OUT/addins" "$OUT/app"
mkdir -p "$OUT/addins" "$OUT/app"

# Add-Ins payload — the .addin from source (avoids any post-stage rewrite),
# plus the bootstrap dll/pdb. Three files total.
cp "$ADDIN_SRC"             "$OUT/addins/RST.addin"
cp "$BOOT_BIN/RST.Bootstrap.dll" "$OUT/addins/"
cp "$BOOT_BIN/RST.Bootstrap.pdb" "$OUT/addins/"

# Keep each engine together with its own UI, dependencies and assets.
# Both MSIs harvest app/ recursively, and so does the release signing job.
stage_engine() {
  local src="$1" dest="$2"
  mkdir -p "$dest"
  cp -r "$src/." "$dest/"
  rm -f "$dest"/RST.Bootstrap.{dll,pdb,deps.json}
  test -s "$dest/RST.Engine.deps.json"
  python3 "$ROOT/build/check-version-stamp.py" "$VERSION" \
    "$dest/RST.Engine.dll" "$dest/RST.UI.dll" "$dest/RST.Core.dll"
}

python3 "$ROOT/build/check-version-stamp.py" "$VERSION" "$OUT/addins/RST.Bootstrap.dll"
stage_engine "$ENGINE_BIN" "$OUT/app"

if [ "$MAJOR" != R27 ]; then
  echo "==> .NET 10 engine for $MAJOR update 5 and later"
  dotnet build "$ROOT/src/RST.Engine/RST.Engine.csproj" -c "$CONFIG" \
    -p:RevitTargetFramework=net10.0-windows -p:Version="$VERSION" --nologo -v minimal
  stage_engine "$ROOT/src/RST.Engine/bin/$CONFIG/net10.0-windows" "$OUT/app/net10"
fi

echo "==> staged:"
( cd "$OUT" && find addins app -type f | sort | sed 's/^/    /' )
echo "==> done"
