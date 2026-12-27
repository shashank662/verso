#!/bin/zsh -f
# Tries out build.sh: installing, updating, removing, and whatever may be in the way. Everything happens in a folder of its own,
# with stand-ins for the compiler, the Keychain and the programs that run, so it takes seconds and can do no harm.
#
#   Tests/build-test.sh
set -uo pipefail
readonly project=${0:A:h:h}

# Should build.sh ever do something it shouldn't, macOS stops it: nothing can be written outside of that folder, no other program
# can be ended, and the real Keychain and the real list of what starts at login are out of reach.
if [[ -z ${VERSO_TEST_ROOM:-} ]]; then
    half() {
        local room=$(mktemp -d "${TMPDIR:-/tmp}/verso-build-test.XXXXXX") result
        room=${room:A}
        VERSO_TEST_ROOM=$room sandbox-exec -D room="$room" -p '(version 1) (allow default)
            (deny file-write*) (allow file-write* (subpath (param "room")) (subpath "/dev"))
            (deny signal) (allow signal (target same-sandbox))
            (deny process-exec (literal "/bin/launchctl") (literal "/usr/bin/open") (literal "/usr/bin/security"))' /bin/zsh -f "$project/Tests/build-test.sh" $1
        result=$?
        rm -rf -- "${room:?}"
        return $result
    }
    half installing & one=$!
    half removing & two=$!
    wait $one; first=$?
    wait $two && (( first == 0 ))
    exit
fi

# Names that a script easily trips over.
readonly room=$VERSO_TEST_ROOM
readonly source="$room/my projects (old) & \$HOME/verso" home="$room/a home; with 'odd' names" fake="$room/fake"
readonly app="$home/Applications/Verso.app" agent="$home/Library/LaunchAgents/local.verso.plist" data="$home/Library/Application Support/Verso"
readonly xcode="$room/Xcode 27.app/Contents/Developer" tools="$room/Command Line Tools"
export FAKE=$fake VERSO_HOME_FOR_TESTS=$home DEVELOPER_DIR=$xcode
unset SDKROOT
setopt extended_glob

# MARK: The stage

standIn() { print -r -- "#!/bin/zsh -f"$'\n'"print -r -- \"${1} \$*\" >> \"\$FAKE/calls.txt\""$'\n'"$2" > "$home/stand-ins/$1"; chmod +x "$home/stand-ins/$1"; }

# Made once, because macOS takes a moment to look at every new program.
prepare() {
    mkdir -p "$home/stand-ins" "$fake" "$source"
    cp "$project/build.sh" "$source/"; cp -R "$project/Support" "$source/"
    # The compiler hands out a program that does nothing.
    standIn xcrun 'print -r -- "${SDKROOT:-none}" >> "$FAKE/sdk.txt"
        case "$*" in
            "swift --version") [[ -z $ANSWER ]] || { print -ru2 -- "$ANSWER"; exit 69 }; print "swift-driver version: 1.1 Apple Swift version $SWIFT (swiftlang)" ;;
            *--show-sdk-version) print $SDK ;;
            *--show-bin-path) print -r -- "$FAKE/products" ;;
            "swift build"*)
                [[ ! -e $FAKE/interrupts ]] || { /bin/kill -TERM $PPID; exit 1 }
                [[ ! -e $FAKE/fails ]] || { cat "$FAKE/fails"; exit 1 }
                mkdir -p "$FAKE/products"; cp /usr/bin/true "$FAKE/products/${@[-1]}" ;;
        esac'
    # Whoever is listed in the file "runs" is running: a number, and whose signature it has.
    standIn pgrep '[[ -s $FAKE/runs ]] || exit 1; cut -d " " -f 1 "$FAKE/runs"'
    standIn codesign 'if [[ ${@[-1]} == +* ]]; then print -u2 "Executable=/x"$'"'\\n'"'"Identifier=$(grep "^${${@[-1]}#+} " "$FAKE/runs" | cut -d " " -f 2)"$'"'\\n'"'"Format=app"; else /usr/bin/codesign "$@"; fi'
    standIn kill '[[ -e $FAKE/stubborn ]] || for number in "${@:2}"; do sed -i "" "/^$number /d" "$FAKE/runs"; done'
    standIn sleep ''
    standIn open ''
    # The file "loaded" names the copy that macOS starts at login.
    standIn launchctl '[[ $1 == bootout || -e $FAKE/loaded ]] || exit 1
        [[ $1 != print ]] || print -r -- "program = $(<"$FAKE/loaded")/Contents/MacOS/Verso"'
    # The file "keychain" has a line for each entry: service, then label.
    standIn security 'touch "$FAKE/keychain"; line=$(grep -n -m 1 "^$3|$5\$" "$FAKE/keychain" | cut -d : -f 1)
        [[ -n $line ]] || exit 44; [[ $1 != delete-generic-password ]] || sed -i "" "${line}d" "$FAKE/keychain"'
}
# An empty home folder, and a Mac on which everything works.
fresh() {
    part=$1
    rm -rf -- "$home"/^stand-ins(DN) "$home"/stand-ins/(ditto|xattr|mv|sw_vers|sysctl)(N) "$fake" "$source/build" "$xcode" "$tools"
    mkdir -p "$fake" "$xcode" "$tools/SDKs/MacOSX26.sdk"
    export SWIFT=6.4.4 SDK=27.3 ANSWER=
}
# An app of that name with another identifier.
stranger() { mkdir -p "$1/Contents"; cp "$source/Support/Info.plist" "$1/Contents/Info.plist"; plutil -replace CFBundleIdentifier -string com.example.verso "$1/Contents/Info.plist"; }
startAtLogin() { mkdir -p "${agent:h}"; plutil -create xml1 "$agent"; plutil -insert Label -string "$1" "$agent"; }
someData() { mkdir -p "$data/Voice" "$data/Backups"; print "SQLite format 3" > "$data/verso.sqlite"; print x > "$data/Voice/a note.m4a"; }
command() { mkdir -p "${1:h}"; ln -s "$2" "$1"; }

typed=/dev/null
run() { "$source/build.sh" "$@" > "$room/output.txt" 2>&1 < $typed; code=$?; output=$(<"$room/output.txt"); calls=$(cat "$fake/calls.txt" 2>/dev/null); rm -f "$fake/calls.txt"; }
answer() { print -rn -- "$1" > "$room/typed.txt"; typed=$room/typed.txt; run uninstall --data; typed=/dev/null; }

checks=0 failures=0
check() {
    (( ++checks ))
    if ! eval "$2"; then (( ++failures )); print -r -- "  ✗ [$part] $1"; print -r -- "exit $code: $output" | sed 's/^/      /'; fi
}
isInstalled() { [[ $(plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist" 2>/dev/null) == local.verso ]] && /usr/bin/codesign --verify --strict "$app" }
isTidy() { local left=("$home"/Applications/.verso-update*(N)); (( ! $#left )) }
# What is at the place of the app, down to the last file.
look() { ls -ldn "$app"; [[ -d $app ]] && ls -lRn "$app/" || cat "$app"; }

prepare
if [[ $1 == installing ]]; then

# MARK: Installing

fresh "first install"
run install
check "it works" '(( code == 0 )) && isInstalled && isTidy'
check "with everything that belongs to it" '[[ -x $app/Contents/MacOS/Verso && -x $app/Contents/Helpers/verso && -f $app/Contents/Resources/AppIcon.icns && -f $app/Contents/Info.plist && ! -e $app/Contents/Resources/Characters ]] && cmp "$source/Support/Characters.json" "$app/Contents/Resources/Characters.json"'
check "and starts it" '[[ $calls == *"open $app"* && $output == *"is installed"* ]]'
check "in a few lines" '(( ${#${(f)output}} <= 4 ))'
check "nothing else appears in the home folder" '[[ -z $(cd $home; ls -A | grep -vx -e Applications -e stand-ins) ]]'

part="update"
touch "$app/Contents/Resources/old"; someData; print "11 local.verso" > "$fake/runs"
run install
check "the new one takes the place of the old one" '(( code == 0 )) && isInstalled && isTidy && [[ ! -e $app/Contents/Resources/old && $output == *"up to date"* ]]'
check "which was asked to quit" '[[ $calls == *"kill -TERM 11"* && ! -s $fake/runs ]]'
check "the data is as it was" '[[ -f "$data/Voice/a note.m4a" && -f $data/verso.sqlite ]]'
print -r -- "$app" > "$fake/loaded"; run install
check "macOS starts it when it starts at login" '[[ $calls == *"kickstart gui/$UID/local.verso"* && $calls != *"open $app"* && $output != *another* ]]'

part="one from a disk image as well"
other=$home/shared/Applications/Verso.app; mkdir -p "${other:h}"; cp -R "$app" "$other"; print -r -- "$other" > "$fake/loaded"; run install
check "the new one is started, not that one" '(( code == 0 )) && [[ $calls == *"open $app"* && $calls != *kickstart* ]]'
check "which stays and is mentioned" '[[ -e $other && $output == *"another Verso in /Applications"* ]]'
rm -rf "$home/shared"; print -r -- "$app" > "$fake/loaded"
mkdir "$home/shared"; ln -s ../Applications "$home/shared/Applications"; run install
check "one folder with two names has only one" '(( code == 0 )) && isInstalled && [[ $output != *another* ]]'
rm "$home/shared/Applications"; rmdir "$home/shared"

part="another program called Verso runs"
print "12 com.example.verso" > "$fake/runs"; run install
check "it is left alone" '(( code == 0 )) && [[ $calls != *kill* && -s $fake/runs ]]'

part="Verso does not quit"
touch "$app/Contents/Resources/old" "$fake/stubborn"; print "13 local.verso" > "$fake/runs"; run install
check "then nothing is changed" '(( code == 1 )) && isTidy && [[ -e $app/Contents/Resources/old && $output == *"still running"* && $calls != *"open $app"* ]]'
run uninstall
check "and nothing removed" '(( code == 1 )) && [[ -e $app && -e $data ]]'

part="the disk is full"
rm "$fake/stubborn" "$fake/runs"; standIn ditto '[[ $2 != */.verso-update.*/* ]] || { mkdir -p "$2/Contents"; exit 1 }; /usr/bin/ditto "$@"'; run install
check "the old one stays" '(( code == 1 )) && isTidy && [[ -e $app/Contents/Resources/old && $output == *"disk full"* ]]'

part="cut short"
rm "$home/stand-ins/ditto"; touch "$fake/interrupts"; run install
check "the old one stays" '(( code == 1 )) && isTidy && [[ -e $app/Contents/Resources/old && $output == *Stopped* ]]'
rm "$fake/interrupts"
left() { local folder="$home/Applications/.verso-update$1"; mkdir -p "$folder"; cp -R "$app" "$folder/$2"; [[ -z ${3:-} ]] || print x > "$folder/$3"; touch -t 202601010000 "$folder"; }
left .aaaaaa old.app; left .bbbbbb new.app; run install
check "what earlier ones left behind is cleared away" '(( code == 0 )) && isInstalled && isTidy'
left .cccccc thesis.app; left .dddddd old.app thesis.txt; left "" old.app; left .eeeeee new.app; touch "$home/Applications/.verso-update.eeeeee"
stranger "$home/Applications/.verso-update.ffffff/old.app"; touch -t 202601010000 "$home/Applications/.verso-update.ffffff"
run install
check "but nothing that has something else in it, belongs to somebody else, or may still be in use" '(( code == 0 )) && isInstalled && [[ $(cd "$home/Applications"; print -r -- .verso-update*/*) == ".verso-update.cccccc/thesis.app .verso-update.dddddd/old.app .verso-update.dddddd/thesis.txt .verso-update.eeeeee/new.app .verso-update.ffffff/old.app .verso-update/old.app" ]]'
rm -rf "$home"/Applications/.verso-update*

part="the new one can’t be put into place"
touch "$app/Contents/Resources/old"; standIn mv '[[ $2 != */new.app ]] || exit 1; /bin/mv "$@"'; run install
check "the old one is back" '(( code == 1 )) && isTidy && [[ -e $app/Contents/Resources/old && $output == *"Nothing was changed"* ]]'
check "and stays closed if it was" '[[ $calls != *"open $app"* && $calls != *kickstart* ]]'
print "14 local.verso" > "$fake/runs"; run install
check "or runs again if it did" '(( code == 1 )) && [[ $calls == *"kill -TERM 14"*"kickstart gui/$UID/local.verso"* ]]'
print "15 local.verso" > "$fake/runs"; standIn mv '[[ $3 != */Applications/Verso.app ]] || exit 1; /bin/mv "$@"'; run install
check "one that is gone can’t be opened" '[[ $calls == *"kill -TERM 15"* && $calls != *"open $app"* && $calls != *kickstart* ]]'
check "if that fails as well, the old one is kept, and how to get it back is said" '(( code == 1 )) && [[ ! -e $app && $output == *"It is safe"* ]]'
rm "$home/stand-ins/mv"; eval "$(grep "^        mv " "$room/output.txt")"
check "and that works" '[[ -e $app/Contents/Resources/old ]]'
rm -rf "$home"/Applications/.verso-update*

part="nothing can be written there"
chmod 500 "$home/Applications"; run install; chmod 700 "$home/Applications"
check "is said, and only that" '(( code == 1 )) && [[ -e $app/Contents/Resources/old && $output == *"~/Applications"*"Nothing was changed"* && $output != *mktemp* ]]'

fresh "the build folder leads somewhere else"
mkdir -p "$room/elsewhere/Verso.app"; print x > "$room/elsewhere/log.txt"; ln -s "$room/elsewhere" "$source/build"; run
check "it is not followed" '(( code == 1 )) && [[ $output == *"is a link"* && -d $room/elsewhere/Verso.app && $(<"$room/elsewhere/log.txt") == x ]]'
rm "$source/build"; mkdir "$source/build"; ln -s "$room/elsewhere/log.txt" "$source/build/log.txt"; ln -s "$room/elsewhere/Verso.app" "$source/build/Verso.app"; run
check "the link at the app’s place stays, and so does the log" '(( code == 1 )) && [[ -L $source/build/Verso.app && -L $source/build/log.txt && $output == *"move it"* ]]'
rm "$source/build/Verso.app"; run
check "a link at the log’s place is replaced" '(( code == 0 )) && [[ $(<"$room/elsewhere/log.txt") == x && -z $(ls -A "$room/elsewhere/Verso.app") && -d $source/build/Verso.app && ! -L $source/build/Verso.app && ! -L $source/build/log.txt ]]'

fresh "another app in the build folder"
stranger "$source/build/Verso.app"; print x > "$source/build/log.txt"; run
check "nothing is changed" '(( code == 1 )) && [[ $calls != *"swift build"* && $(<"$source/build/log.txt") == x && $output == *"build"*"move it"* && $(plutil -extract CFBundleIdentifier raw -o - "$source/build/Verso.app/Contents/Info.plist") == com.example.verso ]]'

fresh "cut short while putting the app together"
standIn xattr '/bin/kill -TERM $PPID; exit 1'; run
check "no half-built app stays behind" '(( code == 1 )) && [[ $output == *Stopped* && $(ls -A "$source/build") == log.txt ]]'
rm "$home/stand-ins/xattr"; run
check "the next build works" '(( code == 0 )) && /usr/bin/codesign --verify --strict "$source/build/Verso.app"'
touch "$source/build/Verso.app/old"; standIn xattr 'exit 1'; run
check "a failed build leaves the last good one in place" '(( code != 0 )) && [[ -e $source/build/Verso.app/old && $(ls -A "$source/build" | wc -l) -eq 2 ]]'

part="a failed swap in the build folder"
rm "$home/stand-ins/xattr"
standIn mv '[[ $2 != build/Verso.app ]] || exit 1; /bin/mv "$@"'; run
check "the previous build stays when it cannot be moved" '(( code == 1 )) && [[ -e $source/build/Verso.app/old && $(ls -A "$source/build" | wc -l) -eq 2 ]]'
standIn mv '[[ $2 != build/.verso-build.*/Verso.app ]] || { /bin/kill -TERM $PPID; exit 1 }; /bin/mv "$@"'; run
check "a failed replacement puts it back even after an interruption" '(( code == 1 )) && [[ -e $source/build/Verso.app/old && $(ls -A "$source/build" | wc -l) -eq 2 ]]'
standIn mv '[[ $3 != build/Verso.app ]] || exit 1; /bin/mv "$@"'; run
kept=("$source"/build/.verso-build.??????/old.app(N/))
check "if both moves fail, cleanup spares the last good build and explains how to restore it" '(( code == 1 && $#kept == 1 )) && [[ ! -e $source/build/Verso.app && -e $kept[1]/old && $output == *"It is safe"* ]]'
rm "$home/stand-ins/mv"
if (( $#kept == 1 )); then
    eval "$(grep "^        mv " "$room/output.txt")"
    check "the recovery command works from outside the project" '[[ -e $source/build/Verso.app/old ]]'
fi

for kind in app link file folder Contents Contents/Info.plist; do
    fresh "something else is at that place: $kind"
    mkdir -p "$home/Applications" "$home/built/Verso.app/Contents"; cp "$source/Support/Info.plist" "$home/built/Verso.app/Contents/"
    case $kind in app) stranger "$app" ;; link) ln -s "$home/built/Verso.app" "$app" ;; file) print x > "$app" ;; folder) mkdir "$app" ;;
        Contents*) mkdir -p "$app/${kind:h}"; ln -s "$home/built/Verso.app/$kind" "$app/$kind" ;;
    esac
    before=$(look)
    run install
    check "it is not replaced" '(( code == 1 )) && [[ $(look) == "$before" && $output == *"something else"* ]] && isTidy'
    check "and that is said before anything is built" '[[ $calls != *"swift build"* ]]'
    run uninstall
    check "nor removed" '(( code == 0 )) && [[ $(look) == "$before" && $output == *"so it stays"* ]]'
    check "nor is what a link leads to" '[[ -f $home/built/Verso.app/Contents/Info.plist ]]'
done

# MARK: Tools

fresh "missing tools"
DEVELOPER_DIR="$room/not there" run
check "is said, with what to do" '(( code == 1 )) && [[ $output == *"not there"* && $output == *"xcode-select --install"* && $output == *"App Store"* && ! -e $source/build/Verso.app ]]'
ANSWER="You have not agreed to the Xcode license agreements." run
check "an open licence as well" '(( code == 1 )) && [[ $output == *licence* && $output == *"xcodebuild -license"* ]]'
ANSWER="xcrun: error: invalid active developer path" run
check "and tools that don’t work" '(( code == 1 )) && [[ $output == *"no working Swift compiler"* ]]'
SWIFT=6.1.2 SDK=26.0 run
check "Swift is too old" '(( code == 1 )) && [[ $output == *"Swift 6.1"* && $output == *"Swift 6.2"* ]]'
SWIFT=6.2 SDK=15.5 run
check "the SDK is too old" '(( code == 1 )) && [[ $output == *"macOS 15.5"* ]]'
SWIFT=6.1 DEVELOPER_DIR= run
check "nothing chosen: each of those on this Mac has a line of its own" '(( code == 1 )) && [[ $output == *$'"'\n'"'"    "*"too old"* && -z $(grep "^[^ ].*too old" "$room/output.txt") ]]'
SWIFT=6.2 SDK=26.0 run
check "the oldest that is good enough" '(( code == 0 )) && [[ -d $source/build/Verso.app ]]'
SWIFT=7.0 SDK=28.1 run
check "and later ones" '(( code == 0 ))'
standIn sw_vers 'print 15.7.1'; run
check "macOS is too old" '(( code == 1 )) && [[ $output == *"macOS 15.7.1"* ]]'

fresh "Command Line Tools"
DEVELOPER_DIR=$tools run
check "are enough, with the SDK of macOS 26" '(( code == 0 )) && [[ $(tail -n 1 "$fake/sdk.txt") == "$tools/SDKs/MacOSX26.sdk" ]]'
SDKROOT=/somewhere/else SDK=26.4 DEVELOPER_DIR=$tools run
check "which is theirs anyway in earlier ones" '(( code == 0 )) && [[ $(tail -n 1 "$fake/sdk.txt") == none ]]'
rm -r "$tools/SDKs/MacOSX26.sdk"; DEVELOPER_DIR=$tools run
check "without it, it takes Xcode" '(( code == 1 )) && [[ $output == *"takes Xcode"* ]]'
mkdir -p "$tools/usr/lib/swift/host/plugins"; touch "$tools/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib"; DEVELOPER_DIR=$tools run
check "unless they have learned about macros" '(( code == 0 )) && [[ $(tail -n 1 "$fake/sdk.txt") == none ]]'
for place in "$xcode" "$xcode/" "${xcode:h:h}"; do
    rm -f "$fake/sdk.txt"; DEVELOPER_DIR=$place run
    check "Xcode uses its own" '(( code == 0 )) && [[ $(tail -n 1 "$fake/sdk.txt") == none && $output == *"from Xcode 27"* ]]'
done
# All others are built into the compiler, or come with both.
found=$(grep -rnE '^[^/]*(@(Entry|Animatable|AnimatableIgnored|Previewable|Model|Query|Generable|Guide)|#(Preview|Predicate|Expression|Playground|bundle))\>' "$project/Sources" --include='*.swift')
output=$found code=0
check "the sources do without macros whose plug-in only comes with Xcode" '[[ -z $found ]]'

fresh "private character release"
archive=Verso-Characters-v4.zip
standIn gh 'cp "$FAKE/pack.zip" "${@[-1]}"'
mkdir -p "$fake/Robin Red"
print artwork > "$fake/Robin Red/idle.png"
(cd "$fake" && zip -q pack.zip "Robin Red/idle.png")
print -r -- "$(shasum -a 256 < "$fake/pack.zip" | cut -d ' ' -f 1)  $archive" > "$source/Support/Characters.sha256"
run install --characters
check "an explicit request fetches the pinned private release" '(( code == 0 )) && [[ $calls == *"gh release download characters-v4 --repo github.com/shashank662/verso --pattern $archive --output build/.verso-build."*"/$archive"* ]]'
check "the signed app contains the pictures without writing to personal data" 'isInstalled && [[ -f "$app/Contents/Resources/Characters/Robin Red/idle.png" && ! -e "$data" ]]'
run
check "later builds use the verified local copy offline" '(( code == 0 )) && [[ $calls != *"gh release"* && -f "$source/build/Verso.app/Contents/Resources/Characters/Robin Red/idle.png" ]]'
part="a disk to share"
disk=$source/build/Verso-1.0.dmg
stage=$fake/staged
resources=$stage/Verso.app/Contents/Resources
# Only its own count. A ZIP that was unpacked inside another project has none.
standIn git '[[ "$*" == "--git-dir=.git rev-list --count HEAD" && ! -e $FAKE/no-git ]] || exit 1; print 274'
standIn hdiutil '
    if [[ $1 == verify ]]; then
        [[ ! -e $FAKE/bad-disk && $(<"$2") == finished ]]
        exit
    fi
    [[ $1 == create && "${@[-1]}" == build/.verso-build.*/Verso-1.0.dmg ]] || exit 1
    for ((i=1; i<$#; i++)); do
        if [[ $argv[i] == -srcfolder ]]; then
            rm -rf "$FAKE/staged"
            cp -R "$argv[i+1]" "$FAKE/staged" || exit 1
        fi
    done
    print partial > "${@[-1]}"
    [[ ! -e $FAKE/interrupts-disk ]] || { /bin/kill -TERM $PPID; exit 1 }
    [[ ! -e $FAKE/fail-disk ]] || exit 1
    print finished > "${@[-1]}"'
someData; installed=$(stat -f %i "$app"); print "17 local.verso" > "$fake/runs"
# Keep the same test after the optional defaults have been removed from the checkout.
print '{}' > "$source/Support/Characters.private.json"
run
check "the regular build includes the optional file and keeps its version" '(( code == 0 )) && cmp "$source/Support/Characters.private.json" "$source/build/Verso.app/Contents/Resources/Characters.private.json" && [[ $(plutil -extract CFBundleVersion raw "$source/build/Verso.app/Contents/Info.plist") == 1 ]]'
touch "$source/build/Verso.app/old"
print previous > "$disk"
for problem in fail-disk bad-disk; do
    touch "$fake/$problem"; run dmg; rm "$fake/$problem"
    check "$problem leaves the previous image and both apps intact" '(( code == 1 )) && [[ $(<"$disk") == previous && $(stat -f %i "$app") == $installed && -e "$source/build/Verso.app/old" && -z $(ls -A "$source/build" | grep "^.verso-build") ]]'
done
touch "$fake/interrupts-disk"; run dmg; rm "$fake/interrupts-disk"
check "stopped in the middle, it says so and leaves them too" '(( code == 1 )) && [[ $output == *Stopped* && $(<"$disk") == previous && -e "$source/build/Verso.app/old" && -z $(ls -A "$source/build" | grep "^.verso-build") ]]'
run dmg
check "only the finished image takes its place" '(( code == 0 )) && [[ $(<"$disk") == finished && $calls == *"hdiutil create"*"-volname Verso"*"-format UDZO"*"hdiutil verify"* ]]'
check "both programs are built for both chips" '[[ $calls == *"--arch arm64 --arch x86_64 --product Verso"*"--arch arm64 --arch x86_64 --product verso-cli"* ]]'
check "the signed app has the commit count" '[[ $(plutil -extract CFBundleVersion raw "$stage/Verso.app/Contents/Info.plist") == 274 ]] && /usr/bin/codesign --verify --strict --deep "$stage/Verso.app"'
check "the link, background and layout are in place" '[[ $(readlink "$stage/Applications") == /Applications ]] && cmp "$stage/.DS_Store" "$source/Support/Disk/Layout" && cmp "$stage/.background.tiff" "$source/Support/Disk/Paper.tiff"'
check "only public defaults, even with a cached pack" '[[ ! -e "$resources/Characters" && ! -e "$resources/Characters.private.json" && -f "$source/build/$archive" && $calls != *"gh release"* ]] && cmp "$source/Support/Characters.json" "$resources/Characters.json"'
check "nothing installed, quit, started or removed" '[[ $(stat -f %i "$app") == $installed && -e "$source/build/Verso.app/old" && -e "$data/verso.sqlite" && -s "$fake/runs" && $calls != *kill* && $calls != *"open "* && $calls != *security* && $calls != *launchctl* ]]'
touch "$fake/no-git"; run dmg
check "without Git the build number stays one" '(( code == 0 )) && [[ $(plutil -extract CFBundleVersion raw "$stage/Verso.app/Contents/Info.plist") == 1 ]]'
rm "$disk"; ln -s "$data" "$disk"; run dmg
check "a link to another folder is left alone" '(( code == 1 )) && [[ -L "$disk" && ! -e "$data/Verso-1.0.dmg" ]]'
rm "$disk"; mkdir "$disk"; run dmg
check "and so is a folder of that name" '(( code == 1 )) && [[ -d "$disk" && -z $(ls -A "$disk") && $output == *"aside"* ]]'
rmdir "$disk"; print x > "$disk"
rm "$disk" "$source/Support/Characters.private.json"; run
check "a normal build needs no private file" '(( code == 0 )) && [[ ! -e "$source/build/Verso.app/Contents/Resources/Characters.private.json" ]]'
run dmg --characters
check "the pack cannot be requested with an image" '(( code == 2 )) && [[ -z $calls ]]'

part="private character release"
print damaged > "$source/build/$archive"
run install
check "a damaged cache leaves both working apps alone" '(( code != 0 )) && [[ $calls != *"gh release"* && -f "$source/build/Verso.app/Contents/Resources/Characters/Robin Red/idle.png" ]] && isInstalled'
rm -f "$source/build/$archive"
print damaged > "$fake/pack.zip"
run --characters
check "a bad download is never cached" '(( code != 0 )) && [[ $output == *"checksum"* && ! -e "$source/build/$archive" ]]'
rm -f "$fake/pack.zip"
run --characters
check "a failed download does not silently build without characters" '(( code != 0 )) && [[ ! -e "$source/build/$archive" && -f "$source/build/Verso.app/Contents/Resources/Characters/Robin Red/idle.png" ]]'

fresh "an older character pack"
mkdir -p "$source/build"; print artwork > "$source/build/Verso-Characters-v1.zip"
run install
check "an older pack isn’t used, and it says how to get the new one" '(( code == 0 )) && [[ $output == *"newer character pack"*"--characters"* && $calls != *"gh release"* && ! -e "$app/Contents/Resources/Characters/Robin Red" ]] && isInstalled'

fresh "Intel"
standIn sysctl 'exit 1'; run
check "it builds for the Mac it runs on" '(( code == 0 )) && [[ $calls == *"--arch x86_64"* && $calls != *"--arch arm64"* ]]'

fresh "it doesn’t compile"
run install; touch "$app/Contents/Resources/old"
print -l "[1 / 9] VersoCore" "error: SwiftCompile normal arm64 failed with a nonzero exit code. Command line: cd /x" "/x/My Folder/A.swift:3:5: error: cannot find 'nope' in scope" "/x/My Folder/A.swift:3:5: error: cannot find 'nope' in scope" > "$fake/fails"
run install
check "the reason is shown once, without the noise" '(( code == 1 )) && [[ $output == *"cannot find '\''nope'\''"* && $output != *"nonzero"* && ${#${(f)output}} -le 6 ]]'
check "the old one stays" '[[ -e $app/Contents/Resources/old ]] && isTidy'
print "Killed: 9" > "$fake/fails"; run
check "without a reason, the end of the output is shown" '[[ $output == *"Killed: 9"* ]]'

fresh "files with notes from Finder"
xattr -wx com.apple.FinderInfo 0000000000000000001000000000000000000000000000000000000000000000 "$source/Support/Info.plist"; xattr -w com.apple.quarantine "0083;0;Browser;" "$source/Support/AppIcon.icns"; run install
check "can be signed" '(( code == 0 )) && isInstalled && [[ -z $(xattr -r "$app" | grep -v provenance) ]]'
xattr -cr "$source/Support"

else

# MARK: Removing

fresh "nothing is there"
run uninstall
check "that is fine" '(( code == 0 )) && [[ $output == *"nothing to remove"* ]]'
answer delete
check "with the data as well" '(( code == 0 )) && [[ $output == *"nothing to remove"* ]]'

all() {
    fresh "$1"
    run install; someData; startAtLogin local.verso; print -r -- "$app" > "$fake/loaded"; print "21 local.verso" > "$fake/runs"
    command "$home/opt/homebrew/bin/verso" "$app/Contents/Helpers/verso"
    print -l "Verso|Verso watch" "Verso 1a2b|Verso watch" "Verso|Verso watch" "Verso|Something else" "Other|Verso watch" "Verso|Verso watch" > "$fake/keychain"
}

drawn() {
    local folder="$home/Library/Caches/local.verso/Ready" none= name
    mkdir -p "$folder"
    for name in "${(l:64::a1:)none}.plist" "${(l:64::b2:)none}.failed" "${(l:64::c3:)none}.plist.part" crash.failed "$@"; do print x > "$folder/$name"; done
}

all "removing"
drawn; run uninstall
check "the pictures drawn ahead of time are gone, with their folders" '[[ -d $home/Library/Caches && ! -e $home/Library/Caches/local.verso ]]'
check "the app, its start at login and the command are gone" '(( code == 0 )) && [[ ! -e $app && ! -e $agent && ! -L $home/opt/homebrew/bin/verso ]]'
check "it was asked to quit, and macOS was told" '[[ $calls == *"kill -TERM 21"* && $calls == *"bootout gui/$UID/local.verso"* ]]'
check "the data is still there, and that is said" '[[ -f "$data/Voice/a note.m4a" && $output == *"still in"*"Keychain"* ]]'
check "and the Keychain was not touched" '[[ $calls != *security* && $(wc -l < "$fake/keychain") -eq 6 ]]'
other=$home/shared/Applications/Verso.app; mkdir -p "${other:h}"; cp -R "$source/build/Verso.app" "$other"; run uninstall
check "one in the Applications of everybody stays and is mentioned" '(( code == 0 )) && [[ -e $other && $output == *"another Verso in /Applications"* ]]'
rm -rf "$home/shared"

part="what belongs to others"
startAtLogin com.example.verso; drawn thesis.plist
command "$home/opt/homebrew/bin/verso" "/somewhere/verso-cli"; mkdir -p "$home/usr/local/bin"; print x > "$home/usr/local/bin/verso"; command "$home/.local/bin/verso" "$app/Contents/Helpers/verso"
run uninstall
check "stays" '(( code == 0 )) && [[ -e $agent && -L $home/opt/homebrew/bin/verso && -f $home/usr/local/bin/verso ]]'
check "also a file of theirs among the pictures" '[[ $(ls "$home/Library/Caches/local.verso/Ready") == thesis.plist ]]'
check "also a command that leads nowhere is recognised as ours" '[[ ! -L $home/.local/bin/verso && $output == *"the verso command"* ]]'
stranger "$home/other/Verso.app"; mkdir -p "$home/other/Verso.app/Contents/Helpers"; print x > "$home/other/Verso.app/Contents/Helpers/verso"
for place in "/somewhere/Other.app/Contents/Helpers/verso" "Verso.app/Contents/Helpers/verso" "$home/other/Verso.app/Contents/Helpers/verso"; do
    command "$home/.local/bin/verso" "$place"; run uninstall
    check "one that leads into another app stays: $place" '(( code == 0 )) && [[ -L $home/.local/bin/verso ]]'
    rm "$home/.local/bin/verso"
done

all "removing the data, but the answer is no"
for word in "" no y yes Delete $'\n' "delete it" "del ete"; do
    answer "$word"
    check "“$word” is not a yes" '(( code == 1 )) && [[ $output == *"Nothing was removed"* && -e $app && -e $agent && -f $data/verso.sqlite && -L $home/opt/homebrew/bin/verso ]]'
    check "nothing was even asked to quit" '[[ $calls != *kill* && $calls != *security* ]]'
done

part="removing the data"
answer $'delete\n'
check "everything is gone" '(( code == 0 )) && [[ ! -e $app && ! -e $agent && ! -e $data && $output == *"your data"* ]]'
check "it says before what will go" '[[ ${output[(i)for good]} -lt ${output[(i)Removed]} && $output == *"Application Support/Verso"* && $output == *Keychain* ]]'
check "in the Keychain only what is Verso’s" '[[ $(<"$fake/keychain") == "Verso 1a2b|Verso watch"$'"'\\n'"'"Verso|Something else"$'"'\\n'"'"Other|Verso watch" ]]'
check "the rest of the Library is untouched" '[[ -d $home/Library/LaunchAgents && -d "$home/Library/Application Support" ]]'

all "something can’t be removed"
mkdir -p "$home/usr/local/bin"; command "$home/usr/local/bin/verso" "$app/Contents/Helpers/verso"; chmod 500 "$home/usr/local/bin"; answer delete; chmod 700 "$home/usr/local/bin"
check "all the rest goes" '(( code == 1 )) && [[ ! -e $app && ! -e $agent && ! -e $data && ! -L $home/opt/homebrew/bin/verso && $(<"$fake/keychain") != *"Verso|Verso watch"* ]]'
check "and it is said, with what helps" '[[ -L $home/usr/local/bin/verso && $output == *"$home/usr/local/bin/verso couldn’t be removed"*"sudo rm"* && $output == *"Removed: the app, its start at login, the verso command, your data."* ]]'

fresh "the data is somewhere else"
mkdir -p "$room/other disk" "${data:h}"; print x > "$room/other disk/verso.sqlite"; ln -s "$room/other disk" "$data"; answer delete
check "a link is not followed" '(( code == 0 )) && [[ -L $data && -f "$room/other disk/verso.sqlite" && $output == *"so it stays"* ]]'
fresh "the backups are somewhere else"
mkdir -p "$data"; touch "$data/thesis.txt" "$room/other disk/verso-1.sqlite"; ln -s "$room/other disk" "$data/Backups"; answer delete
check "a linked folder proves nothing" '(( code == 0 )) && [[ -f $data/thesis.txt && -L $data/Backups && $output != *"everything you wrote down"* ]]'
fresh "a folder of the same name"
for thing in thesis.txt Inbox/letter.json Backups/thesis.sqlite damaged.sqlite verso.sqlite/letter.txt Voice/song.m4a; do
    rm -rf "$data"; mkdir -p "$data/${thing:h}"; print x > "$data/$thing"; answer delete
    check "is left alone, with $thing in it" '(( code == 0 )) && [[ -f $data/$thing && $output == *"so it stays"* && $output != *"everything you wrote down"* ]]'
done
for thing in verso.sqlite Backups/verso-2026-01-01.sqlite damaged-2026-01-01.sqlite; do
    rm -rf "$data"; mkdir -p "$data/${thing:h}"; print x > "$data/$thing"; answer delete
    check "is Verso’s, with $thing in it" '(( code == 0 )) && [[ ! -e $data && $output == *"everything you wrote down"* ]]'
done

# MARK: The folder for tests

fresh "a folder that makes no sense"
for folder in "" "relative" "$room/missing" "/" "//" "$HOME" "$HOME/" "${HOME:l}" "$HOME/Library/.."; do
    VERSO_HOME_FOR_TESTS=$folder run uninstall
    check "“$folder” is refused" '(( code == 1 )) && [[ $output == *VERSO_HOME_FOR_TESTS* && $calls != *kill* ]]'
done

part="how it is called"
run uninstall --all; check "unknown words do nothing" '(( code == 2 )) && [[ $output == *"build.sh install"* && -z $calls ]]'
run install uninstall; check "nor do two at once" '(( code == 2 )) && [[ -z $calls ]]'
run help; check "help helps" '(( code == 0 )) && [[ $output == *"build.sh dmg"*"uninstall --data"* ]]'

fi
print "$1: $checks checks, $failures failed"
(( failures == 0 ))
