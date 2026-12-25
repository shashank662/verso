#!/bin/zsh -f
# Builds Verso on this Mac.
#
#   ./build.sh                     makes build/Verso.app
#   ./build.sh install             puts it into ~/Applications and starts it. The same command updates it
#   Add --characters to either command to fetch the private character pack once with gh.
#   ./build.sh dmg                 makes a disk image to share, for Apple silicon and Intel, without the private pack
#   ./build.sh uninstall           removes it again. What you wrote down stays
#   ./build.sh uninstall --data    removes that as well, after asking

# Started as "sh build.sh", it would be read by the wrong shell.
[ -n "${ZSH_VERSION:-}" ] || exec /bin/zsh -f "$0" "$@"
set -euo pipefail
readonly self=${0:A}
cd -- "${self:h}"
# Apple's own tools, whatever else is installed.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

room=    # where an update is put together, while there is one. Only ever a folder that this run has made
closed=    # an update has asked Verso to quit
# Says what is wrong and what helps. Whatever was only half done is cleared away, and an update that fails leaves you with the old
# one running, as before.
stop() {
    [[ -z $room ]] || rm -rf -- "$room" || true
    print -ru2 -- $'\n'"$1"
    if [[ -n $closed && -z $(running) ]] && isVerso "$target"; then start || true; fi
    exit 1
}
trap 'stop "Stopped."' INT TERM HUP

# MARK: Where things are

# VERSO_HOME_FOR_TESTS names a folder that takes the place of your home folder, so that all of this can be tried out without
# touching anything real. Whatever reaches beyond files, such as quitting a program or the Keychain, doesn't happen then, unless
# that folder has a stand-in for it. Tests/build-test.sh does this.
if (( ${+VERSO_HOME_FOR_TESTS} )); then
    # Empty or mistyped must never end up meaning the real one.
    [[ $VERSO_HOME_FOR_TESTS == /* && -d $VERSO_HOME_FOR_TESTS ]] || stop "VERSO_HOME_FOR_TESTS has to be the full path of a folder."
    trial=${VERSO_HOME_FOR_TESTS:A}
    [[ ! $trial -ef / && ! $trial -ef $HOME ]] || stop "VERSO_HOME_FOR_TESTS has to be a folder of its own, not the real one."
    home=$trial
    links=("$trial/opt/homebrew/bin/verso" "$trial/usr/local/bin/verso" "$trial/.local/bin/verso")
    other=$trial/shared/Applications/Verso.app
    PATH=$trial/stand-ins:$PATH
else
    trial=
    [[ ${HOME:-} == /?* && -d $HOME ]] || stop "Your home folder can’t be found."
    home=$HOME
    links=(/opt/homebrew/bin/verso /usr/local/bin/verso "$HOME/.local/bin/verso")    # as in CommandTool, System.swift
    other=/Applications/Verso.app    # where the one from a disk image goes
fi
readonly trial home links other
readonly target=${home:?}/Applications/Verso.app
readonly agent=${home:?}/Library/LaunchAgents/local.verso.plist
readonly data="${home:?}/Library/Application Support/Verso"
readonly ready=${home:?}/Library/Caches/local.verso    # as in Home.swift
(( EUID )) || stop "Please run this without sudo. Verso is only for you, and needs no special rights."

# MARK: What is what

# Verso itself, and not another app of that name, a link, or something else.
isVerso() {
    [[ -d $1 && ! -L $1 && ! -L $1/Contents && -f $1/Contents/Info.plist && ! -L $1/Contents/Info.plist &&
       $(plutil -extract CFBundleIdentifier raw -o - "$1/Contents/Info.plist" 2>/dev/null) == local.verso ]]
}
isAgent() { [[ -f $agent && ! -L $agent && $(plutil -extract Label raw -o - "$agent" 2>/dev/null) == local.verso ]] }
# Verso may be gone already, but if something is still there, it has to be Verso.
isCommand() {
    local leads
    leads=$(readlink "$1") && [[ $leads == /*/Verso.app/Contents/Helpers/verso ]] || return 1
    [[ ! -e $leads ]] || isVerso "${leads%/Contents/Helpers/verso}"
}
# Only a database shows that the folder is Verso's: the one in use, a backup of it, or a damaged one that was set aside.
isData() {
    local found
    [[ -d $data && ! -L $data ]] || return 1
    found=("$data"/{verso,damaged-*}.sqlite(N.))
    [[ -L $data/Backups ]] || found+=("$data"/Backups/verso-*.sqlite(N.))
    (( $#found ))
}

# For everything that reaches beyond files. In a trial only a stand-in may answer.
outside() { [[ -z $trial || -x $trial/stand-ins/$1 ]] && command "$@" }

# The numbers of the copies that run right now. Their signature tells, because another program may have the same name.
running() {
    local number
    for number in $(outside pgrep -x -U $UID Verso); do
        [[ $(codesign -d --verbose=1 +$number 2>&1) != *Identifier=local.verso$'\n'* ]] || print $number
    done
}

# Asks Verso to quit, so that what is being typed is saved, and waits until it has.
quit() {
    local numbers=($(running))
    (( $#numbers )) || return 0
    outside kill -TERM $numbers || true
    repeat 40; do [[ -n $(running) ]] || return 0; sleep 0.25; done
    stop "Verso is still running, so nothing was changed. Quit it with a right-click on the figure, then run this again."
}

# With "Start at login" on, macOS brings Verso back after a crash, but only if macOS has started it. What it would start may be
# the other copy, if that one was in use.
start() {
    if [[ $(outside launchctl print "gui/$UID/local.verso" 2>/dev/null) == *"program = $target/"* ]] &&
       outside launchctl kickstart "gui/$UID/local.verso" 2>/dev/null; then return 0; fi
    outside open "$target"
}
mentionOther() {
    if isVerso "$other" && [[ ! $other -ef $target ]]; then print "There is another Verso in /Applications, from a disk image. Move it to the Trash in Finder, so that nobody opens it by mistake."; fi
}

# MARK: Building

# Looks for tools that can build Verso, and says how to get them if there are none.
findTools() {
    local system=$(sw_vers -productVersion) chosen=${DEVELOPER_DIR:-} place name about swift sdk places=() problems=()
    (( ${system%%.*} >= 26 )) || stop "Verso needs macOS 26 or later, and this Mac has macOS $system. Look for an update in System Settings, General, Software Update."
    # Xcode first, even when xcode-select points somewhere else.
    if [[ -n $chosen ]]; then places=("$chosen")
    else places=(/Applications/Xcode.app/Contents/Developer "$(xcode-select -p 2>/dev/null || true)" /Library/Developer/CommandLineTools); fi
    unset SDKROOT
    for place in ${(u)places}; do
        place=${place:A}
        [[ $place != *.app ]] || place+=/Contents/Developer
        if [[ ! -d $place ]]; then
            [[ -z $chosen ]] || problems+=("DEVELOPER_DIR is set to $place, and there is no such folder.")
            continue
        fi
        name="Command Line Tools"
        [[ $place != *.app/Contents/Developer ]] || name=${place:h:h:t:r}
        export DEVELOPER_DIR=$place
        if ! about=$(xcrun swift --version 2>&1); then
            if [[ $about == *[Ll]icense* ]]; then problems+=("$name: Apple wants you to accept its licence first. This shows it and asks:"$'\n\n'"        sudo ${(q-)place}/usr/bin/xcodebuild -license")
            else problems+=("$name: there is no working Swift compiler in $place."); fi
            continue
        fi
        sdk=$(xcrun --sdk macosx --show-sdk-version 2>/dev/null) || sdk=
        sdk=${sdk:-0} swift=0
        [[ ! $about =~ 'Swift version ([0-9]+)\.([0-9]+)' ]] || swift=$(( match[1] * 100 + match[2] ))
        if (( swift < 602 || ${sdk%%.*} < 26 )); then
            problems+=("$name: too old, with Swift $(( swift / 100 )).$(( swift % 100 )) and the SDK of macOS $sdk.")
            continue
        fi
        # Since the SDK of macOS 27, @State is a macro in SwiftUI, and the plug-in for those only comes with Xcode. The Command Line
        # Tools also bring the SDK of macOS 26, which does without. Set this by hand to call swift yourself.
        if [[ $name == "Command Line Tools" && ! -e $place/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib ]] && (( ${sdk%%.*} > 26 )); then
            if [[ ! -d $place/SDKs/MacOSX26.sdk ]]; then
                problems+=("$name: they no longer bring the SDK of macOS 26, and with a later one it takes Xcode.")
                continue
            fi
            export SDKROOT=$place/SDKs/MacOSX26.sdk
        fi
        print -r -- "Building with Swift $(( swift / 100 )).$(( swift % 100 )) from ${name/#Command/the Command}. The first time takes a minute or two."
        return 0
    done
    (( $#problems )) || problems=("There is no Swift compiler on this Mac.")
    stop "Verso can’t be built yet.

${(F)${(@)problems/#/    }}

It takes Swift 6.2 and the SDK of macOS 26, or later. Both come with Apple’s Command Line Tools:

        xcode-select --install

or with Xcode from the App Store. If you have them already, update them in System Settings, General, Software Update."
}

# What the compiler says only matters when something fails.
quietly() {
    if "$@" >> build/log.txt 2>&1; then return 0; fi
    local errors=$(grep -E '^(/.*: )?(fatal )?error: ' build/log.txt | grep -v 'nonzero exit code' | cut -c 1-300 | awk '!seen[$0]++' | head -n 20)
    stop "That didn’t work:

${errors:-$(tail -n 20 build/log.txt | cut -c 1-300)}

All of the output is in build/log.txt."
}

checkBuild() {
    [[ ! -L build ]] || stop "The folder “build” is a link to somewhere else. Remove it, then run this again."
    [[ ! -e build/Verso.app && ! -L build/Verso.app ]] || isVerso build/Verso.app || stop "There is something else called Verso.app in build.
Rename it or move it away, then run this again."
}

# Both the build and the installed app are replaced only after the new one has been signed and checked.
replaceApp() {
    local new=$1 destination=$2 old=$room/old.app replacing=0
    trap '' INT TERM HUP    # do not let cleanup run between the moves
    if [[ -e $destination ]]; then
        mv -- "$destination" "$old" || stop "The old Verso can’t be replaced. Nothing was changed."
        replacing=1
    fi
    if ! mv -- "$new" "$destination"; then
        if (( replacing )) && ! mv -- "$old" "$destination"; then
            room=    # neither stop nor the EXIT trap may remove the only good copy
            stop "The new Verso couldn’t be put into place, and the old one couldn’t be put back. It is safe, though. Move it back like this:

        mv ${(q-)old:a} ${(q-)destination:a}"
        fi
        stop "The new Verso couldn’t be put into place. Nothing was changed."
    fi
    rm -rf -- "$room" || true    # the new one is in place whatever happens to the old one
    room=
    trap 'stop "Stopped."' INT TERM HUP
}

# Personal pictures never enter a build. Only the archive pinned by this checkout can be unpacked.
includeCharacters() {
    local app=$1 option=$2 version=v2
    local archive=Verso-Characters-$version.zip
    local cache=build/$archive copy=$room/$archive older=(build/Verso-Characters-*.zip(N))
    if [[ -e $cache || -L $cache ]]; then
        [[ -f $cache && ! -L $cache ]] || stop "$cache must be a regular file."
        cp "$cache" "$copy"
    elif [[ $option == --characters ]]; then
        local PATH=$PATH
        [[ -n $trial ]] || PATH=$PATH:/opt/homebrew/bin:/usr/local/bin
        (( $+commands[gh] )) || stop "Install GitHub CLI and run gh auth login, or put the private release archive at $cache."
        gh release download characters-$version --repo github.com/shashank662/verso --pattern "$archive" --output "$copy" ||
            stop "Couldn’t download the private character pack. Check gh auth status and access to shashank662/verso."
    else
        # The one from before doesn't fit this version, and nobody should lose their characters without a word.
        (( ! $#older )) || print -r -- "There is a newer character pack. Add --characters to fetch it. Until then this copy of Verso comes without one."
        return 0
    fi
    local manifest=$PWD/Support/Characters.sha256
    (cd "$room" && shasum -a 256 --check --status "$manifest") ||
        stop "The character pack failed its checksum. Remove any damaged $cache and retry with --characters."
    unzip -q "$copy" -d "$app/Contents/Resources/Characters" || stop "Couldn’t unpack the private character pack."
    if [[ ! -e $cache ]]; then mv -- "$copy" "$cache"; fi
}

# Make and check the whole disk beside the previous one. One rename replaces it, without touching either app.
makeDisk() {
    local app=$1 disk=$room/disk version image
    version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    image=Verso-$version.dmg
    [[ ! -L build/$image && ( ! -e build/$image || -f build/$image ) ]] || stop "Move build/$image aside and try again."
    mkdir "$disk"
    mv -- "$app" "$disk/"
    ln -s /Applications "$disk/Applications"
    cp -X Support/Disk/Layout "$disk/.DS_Store"
    cp -X Support/Disk/Paper.tiff "$disk/.background.tiff"
    quietly hdiutil create -volname Verso -fs HFS+ -format UDZO -srcfolder "$disk" "$room/$image"
    quietly hdiutil verify "$room/$image"
    mv -- "$room/$image" "build/$image"
    print -r -- "Built build/$image ($(du -sh "build/$image" | cut -f 1 | tr -d ' '))."
}

build() {
    checkBuild
    findTools
    # Asked this way because a terminal that runs under Rosetta takes every Mac for one with an Intel chip.
    local option=${1:-} bin count archs=(--arch x86_64)
    if [[ $option == dmg ]]; then archs=(--arch arm64 --arch x86_64)
    elif [[ $(sysctl -n hw.optional.arm64 2>/dev/null) == 1 ]]; then archs=(--arch arm64); fi
    mkdir -p build
    rm -f build/log.txt
    quietly xcrun swift build -c release $archs --product Verso
    quietly xcrun swift build -c release $archs --product verso-cli
    bin=$(xcrun swift build -c release $archs --show-bin-path)

    # Leave the last good build alone until everything has worked, even when cut short.
    room=$(mktemp -d build/.verso-build.XXXXXX)
    trap '[[ -z $room ]] || rm -rf -- "$room"' EXIT
    local app=$room/Verso.app
    mkdir -p $app/Contents/{MacOS,Helpers,Resources}
    cp "$bin/Verso" $app/Contents/MacOS/Verso
    cp "$bin/verso-cli" $app/Contents/Helpers/verso
    quietly xcrun strip -x $app/Contents/MacOS/Verso $app/Contents/Helpers/verso
    cp Support/Info.plist $app/Contents/Info.plist
    cp Support/AppIcon.icns $app/Contents/Resources/AppIcon.icns
    cp Support/Characters.json $app/Contents/Resources/Characters.json
    if [[ $option == dmg ]]; then
        count=$(git --git-dir=.git rev-list --count HEAD 2>/dev/null) || count=1
        plutil -replace CFBundleVersion -string "$count" "$app/Contents/Info.plist"
    else
        if [[ -f Support/Characters.private.json ]]; then cp Support/Characters.private.json $app/Contents/Resources/; fi
        includeCharacters "$app" "$option"
    fi
    # Notes that Finder, iCloud or a browser left on the files. codesign refuses to work with some of them.
    xattr -cr $app

    # Signed ad hoc. macOS ties microphone and notification permission to the signature, and without the fixed
    # requirement below it would treat every rebuild as a new app and ask again.
    quietly codesign --force --sign - --identifier local.verso.command $app/Contents/Helpers/verso
    quietly codesign --force --sign - --identifier local.verso -r='designated => identifier "local.verso"' $app
    quietly codesign --verify --strict $app
    if [[ $option == dmg ]]; then makeDisk "$app"; return; fi
    checkBuild
    replaceApp "$app" build/Verso.app
    print -r -- "Built build/Verso.app ($(du -sh build/Verso.app | cut -f 1 | tr -d ' '))."
}

# MARK: Installing

# Only Verso is ever replaced by Verso.
checkTarget() {
    [[ ! -e $target && ! -L $target ]] || isVerso "$target" || stop "There is something else called Verso.app in ~/Applications, not this one. Nothing was changed.
Rename it or move it away, then run this again."
}

# An update that was cut short by a power failure leaves its folder behind. One that is younger than an hour may still be in use, and
# whatever has anything else in it is none of Verso's business.
clearLeftovers() {
    local folder thing
    for folder in "${target:h}"/.verso-update.??????(N/mh+0); do
        for thing in "$folder"/*(ND); do [[ ${thing:t} == (old|new).app ]] && isVerso "$thing" || continue 2; done
        rm -rf -- "$folder"
    done
}

install() {
    checkTarget
    build "$@"
    local news="installed"
    [[ ! -e $target ]] || news="up to date"

    # First next to the old one, so that a full disk never leaves you without Verso.
    mkdir -p -- "${target:h}"
    room=$(mktemp -d "${target:h}/.verso-update.XXXXXX" 2>/dev/null) || stop "Nothing can be written into ~/Applications. Nothing was changed."
    ditto build/Verso.app "$room/new.app" && codesign --verify --strict "$room/new.app" || stop "Verso couldn’t be copied into ~/Applications. Nothing was changed. Is the disk full?"
    closed=$(running)
    quit
    checkTarget
    replaceApp "$room/new.app" "$target"
    closed=
    clearLeftovers || true

    if start; then
        print -r -- "Verso is $news and on your screen. Click the figure to open it, right-click it for everything else."
    else print -r -- "Verso is $news, but didn’t start. Open it in ~/Applications."; fi
    mentionOther
}

# MARK: Removing

# Before anything happens, so that a No leaves everything as it was.
confirm() {
    local answer=
    print "This removes Verso and all it knows, for good:"
    if isData; then print -r -- "  • ~/Library/Application Support/Verso ($(du -sh "$data" 2>/dev/null | cut -f 1 | tr -d ' ')): everything you wrote down, recordings, your own characters, and all backups"; fi
    print "  • the tokens of your watchlist in the Keychain"
    print -n "Type “delete” to go on, or anything else to stop: "
    read -r answer || true
    [[ $answer == delete ]] || stop "Nothing was removed."
}

# Pictures that were drawn ahead of time. Only what Verso puts there, and the folders once they are empty.
clearReady() {
    local file
    [[ -d $ready/Ready && ! -L $ready && ! -L $ready/Ready ]] || return 0
    for file in "$ready"/Ready/*(N.); do
        if [[ ${file:t} =~ '^([0-9a-f]{64}|crash)\.(plist|failed)(\.part)?$' ]]; then rm -f -- "$file"; fi
    done
    rmdir -- "$ready/Ready" "$ready" 2>/dev/null || true
}

# What can't be removed is said, with what helps, and doesn't keep the rest from going.
remove() {
    if rm -rf -- "$1" 2>/dev/null; then removed+=("$2"); else print -r -- "$1 couldn’t be removed. $3"; code=1; fi
}

uninstall() {
    local link code=0 removed=()
    [[ ${1:-} != --data ]] || confirm
    quit
    if isVerso "$target"; then remove "$target" "the app" "Move it to the Trash in Finder."
    elif [[ -e $target || -L $target ]]; then print "Verso.app in ~/Applications isn’t this one, so it stays."; fi
    outside launchctl bootout "gui/$UID/local.verso" 2>/dev/null || true
    clearReady || true
    if isAgent; then remove "$agent" "its start at login" "Move it to the Trash in Finder."; fi
    for link in $links; do if isCommand "$link"; then remove "$link" "the verso command" "This does it: sudo rm ${(q-)link}"; fi; done

    if [[ ${1:-} == --data ]]; then
        if isData; then remove "$data" "your data" "Move what is left of it to the Trash in Finder."
        elif [[ -e $data || -L $data ]]; then print "~/Library/Application Support/Verso isn’t a folder of this Verso, so it stays."; fi
        # They mean nothing without the data. Service and label are those of Secrets.swift, and one is removed at a time.
        repeat 1000; do outside security delete-generic-password -s Verso -l "Verso watch" >/dev/null 2>&1 || break; done
        if outside security find-generic-password -s Verso -l "Verso watch" >/dev/null 2>&1; then print "Some tokens could not be removed. Open Keychain Access and look for “Verso watch”."; code=1; fi
    fi
    if (( $#removed )); then print -r -- "Removed: ${(j:, :)removed}."; elif (( ! code )); then print "There was nothing to remove."; fi
    if [[ ${1:-} != --data ]] && isData; then print "What you wrote down is still in ~/Library/Application Support/Verso, and tokens you gave to Verso are still in the Keychain. To remove both: ./build.sh uninstall --data"; fi
    mentionOther
    return $code
}

case "$*" in
    "" | --characters | dmg) build "$@" ;;
    install | "install --characters") shift; install "$@" ;;
    uninstall) uninstall ;;
    "uninstall --data") uninstall --data ;;
    help | -h | --help) sed -n 's/^#   //p' "$self" ;;
    *) sed -n 's/^#   //p' "$self" >&2; exit 2 ;;
esac
