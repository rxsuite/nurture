#!/bin/sh
# Downloads the official command-line tools into release/cache/tools, checking each download's published checksum.
set -eu
cd "$(dirname "$0")"
NODE=v26.14.0 GH=2.106.0 STRIPE=1.55.17 VERCEL=68.0.0 WRANGLER=4.170.0
rm -rf cache/tools
mkdir -p cache/dl cache/tools/bin cache/tools/licences
cd cache/dl
get() { [ -f "$(basename "$1")" ] || curl -fsSLO --proto '=https' "$1"; }
check() { grep " $1\$" "$2" | shasum -a 256 -c - ; }

get https://nodejs.org/dist/$NODE/node-$NODE-darwin-arm64.tar.gz
get https://nodejs.org/dist/$NODE/SHASUMS256.txt
check node-$NODE-darwin-arm64.tar.gz SHASUMS256.txt
get https://github.com/cli/cli/releases/download/v$GH/gh_${GH}_macOS_arm64.zip
get https://github.com/cli/cli/releases/download/v$GH/gh_${GH}_checksums.txt
check gh_${GH}_macOS_arm64.zip gh_${GH}_checksums.txt
get https://github.com/stripe/stripe-cli/releases/download/v$STRIPE/stripe_${STRIPE}_mac-os_arm64.tar.gz
get https://github.com/stripe/stripe-cli/releases/download/v$STRIPE/stripe-mac-checksums.txt
check stripe_${STRIPE}_mac-os_arm64.tar.gz stripe-mac-checksums.txt

T=../tools
rm -rf unpack && mkdir -p unpack/stripe
tar -xzf node-$NODE-darwin-arm64.tar.gz -C unpack
unzip -q gh_${GH}_macOS_arm64.zip -d unpack
tar -xzf stripe_${STRIPE}_mac-os_arm64.tar.gz -C unpack/stripe
N=unpack/node-$NODE-darwin-arm64
cp $N/bin/node $T/bin/node
cp $N/LICENSE $T/licences/node.txt
cp unpack/gh_${GH}_macOS_arm64/bin/gh $T/bin/gh
cp unpack/gh_${GH}_macOS_arm64/LICENSE $T/licences/gh.txt
cp unpack/stripe/stripe $T/bin/stripe
if [ -f unpack/stripe/LICENSE ]; then cp unpack/stripe/LICENSE $T/licences/stripe.txt; fi

# npm checks each package against the registry's integrity hash. Install scripts are not run.
PATH="$PWD/$N/bin:$PATH" npm install --prefix $T/node --ignore-scripts --omit=dev --no-audit --no-fund vercel@$VERCEL wrangler@$WRANGLER
for t in vercel wrangler; do
  if [ $t = vercel ]; then f=vercel/dist/vc.js; else f=wrangler/bin/wrangler.js; fi
  test -f "$T/node/node_modules/$f"
  printf '#!/bin/sh\nd="$(cd "$(dirname "$0")/.." && pwd)"\nexec "$d/bin/node" "$d/node/node_modules/%s" "$@"\n' "$f" > $T/bin/$t
  chmod +x $T/bin/$t
done
for t in node gh stripe vercel wrangler; do echo "$t: $($T/bin/$t --version 2>&1 | head -1)"; done
