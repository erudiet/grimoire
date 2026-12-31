#!/bin/sh
# Checks the code in the README against the last commit, in new projects that add Grimoire the way a game does.
# The first program has to print the text block below it. The rest has to compile, as one game.
# Run it from the root of the checkout: sh .github/check-readme.sh
set -eu
repo=$(pwd)
rev=$(git rev-parse HEAD)
# The grid gets Grimoire from the same local clone, which Blood allows only for testing.
export BLOOD_PKG_ALLOW_LOCAL=1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

awk -v dir="$work" '
    /^```blood$/ { n++; out = dir (n == 1 ? "/hello.blood" : "/game.blood"); next }
    /^```text$/ && n == 1 { out = dir "/want.txt"; next }
    /^```/ { out = ""; next }
    out != "" { print > out }
' README.md
for f in hello.blood game.blood want.txt; do
    [ -s "$work/$f" ] || { echo "README.md has nothing for $f" >&2; exit 1; }
done

add() { blood pkg add "file://$repo" --rev="$rev" --path "pkg/$1" --name "$1"; }

cd "$work"
blood new hello > /dev/null
cd hello
add grimoire
mv ../hello.blood main.blood
blood run > ../got.txt
diff ../want.txt ../got.txt
echo "ok: the first program prints what the README says"

cd "$work"
blood new game --lib > /dev/null
cd game
add grimoire
add grimoire_grid
# Only the README's code, without what a new project starts with.
for f in *.blood; do [ "$f" = package.blood ] || rm "$f"; done
mv ../game.blood game.blood
blood check
echo "ok: the rest of the README compiles"
