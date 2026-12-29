#!/bin/zsh
# Tests the packages and builds both apps, side by side. Fails if any of them does.
#   scripts/check.sh                   everything
#   scripts/check.sh packages          every package's tests
#   scripts/check.sh VaultKit mac      one package's tests, and the Mac app
# Names: packages, mac, ios, or a package. Logs and builds go in build/check, which git ignores.
R=${0:A:h:h}; D=$R/build/check; P=(EditorKit IndexKit VaultKit ClipKit MarkdownKit)
W=($@); (( $# )) || W=(packages mac ios)
for w in $W; do (( ${P[(Ie)$w]} )) || [[ $w == (packages|mac|ios) ]] || { echo "Unknown: $w. Use packages, mac, ios, or one of: $P"; exit 2 }; done
(( ${W[(Ie)packages]} )) && W=($P ${W:#packages}); W=(${(u)W})
cd $R; mkdir -p $D/logs; rm -rf $D/failed; mkdir $D/failed

# EditorKit's tests, in eight parts at once: seven of named suites, and one of everything else.
editorkit() {
  cd $R/Packages/EditorKit; swift build --build-tests > $D/logs/EditorKit.log 2>&1 || return 1
  local names=($(grep -hoE "^(@MainActor )?(final )?(struct|class) [A-Za-z0-9]+Tests" Tests/EditorKitTests/*.swift | awk '{print $NF}')) all=() i n part pids=() bad=0
  for i in 1 2 3 4 5 6 7; do
    part=(); for ((n=i; n<=$#names; n+=7)); do part+=$names[n]; done; all+=($part)
    swift test --skip-build --filter "\\.(${(j:|:)part})/" > $D/logs/EditorKit.$i.log 2>&1 &
    pids+=$!
  done
  swift test --skip-build --skip "\\.(${(j:|:)all})/" > $D/logs/EditorKit.8.log 2>&1 &
  pids+=$!
  for i in $pids; do wait $i || bad=1; done
  cat $D/logs/EditorKit.[1-8].log >> $D/logs/EditorKit.log
  return $bad
}
package() { cd $R/Packages/$1 && swift test > $D/logs/$1.log 2>&1 }
app() { # name, scheme, destination
  xcodebuild -project Point.xcodeproj -scheme $2 -configuration Debug -destination $3 -derivedDataPath $D/$1 build > $D/logs/$1.log 2>&1
}

if (( ${W[(Ie)mac]} || ${W[(Ie)ios]} )); then xcodegen --quiet || exit 1; fi
for w in $W; do
  case $w in
    mac) (app mac Point-Mac 'platform=macOS' || touch $D/failed/mac) & ;;
    ios) (app ios Point-iOS 'generic/platform=iOS Simulator' || touch $D/failed/ios) & ;;
    EditorKit) (editorkit || touch $D/failed/EditorKit) & ;;
    *) (package $w || touch $D/failed/$w) & ;;
  esac
done
wait

for w in $W; do
  [[ -e $D/failed/$w ]] && echo "$w: FAILED (build/check/logs/$w.log)" || echo "$w: passed"
  grep -E 'error:|recorded an issue|Test run with' $D/logs/$w.log | sort -u | tail -20 | sed 's/^/  /'
done
failed=($D/failed/*(N)); exit $(( $#failed > 0 ))
