#!/bin/bash
set -euo pipefail
umask 077
cd "${CM_BUILD_DIR:?}"
test "$(uname -sm)" = 'Darwin arm64'
xcodebuild -version
xcodebuild -version | grep -Fx 'Build version 17F113'
xcrun --sdk iphoneos --show-sdk-version
df -h .
PYBIN=$(command -v python3)
if ! "$PYBIN" -c 'import tomllib' 2>/dev/null; then
  brew install python@3.12
  export PATH="$(brew --prefix python@3.12)/libexec/bin:$PATH"
fi
python3 -c 'import tomllib'
export GITHUB_WORKSPACE="$(mktemp -d "$CM_BUILD_DIR/.m20.XXXXXXXX")"
export RUNNER_TEMP="$GITHUB_WORKSPACE/tmp" UNIXNU_DATA_GIB=104
mkdir "$RUNNER_TEMP"
mkdir "$GITHUB_WORKSPACE/comparison"
cp -R "$CM_BUILD_DIR/m20" "$GITHUB_WORKSPACE/comparison/"
cd "$GITHUB_WORKSPACE"
fetch() {
  local dest="$1" repo="$2" pin="$3"
  git init -q "$dest"
  git -C "$dest" remote add origin "https://github.com/$repo.git"
  git -C "$dest" fetch --quiet --no-tags --depth 1 origin "$pin"
  git -C "$dest" checkout -q --detach "$pin"
  test "$(git -C "$dest" rev-parse HEAD)" = "$pin"
}
fetch selector lihaoyun6/Sheng-XNU-DualBooter a41bf057318caa764bdf21229bc4e3ac4f79574f
fetch device UniXNU/UniXNU-sheng d08f67e108e3a123ad42b42c308fbc417da20951
GIT_ALLOW_PROTOCOL=https git -C device submodule update --init --recursive --depth 1 --jobs 3
git -C device submodule status --recursive > "$RUNNER_TEMP/device.modules"
if grep -E '^[+U-]' "$RUNNER_TEMP/device.modules"; then exit 1; fi
fetch UniXNU UniXNU/UniXNU 114d5fa7cfd0a8108a5c40e95dea0fd6c6aa1197
GIT_ALLOW_PROTOCOL=https git -C UniXNU submodule update --init --recursive --depth 1 --jobs 3
git -C UniXNU submodule status --recursive > "$RUNNER_TEMP/UniXNU.modules"
if grep -E '^[+U-]' "$RUNNER_TEMP/UniXNU.modules"; then exit 1; fi
fetch NativeMetal UniXNU/NativeMetal 2ff51c48d99817a3ae586108388e8a3af4cd219b
fetch uefi-sheng UniXNU/uefi-sheng f8cd5789f33614fabee0901fbb512b050efbaa58
test "$(cat "$RUNNER_TEMP"/*.modules | wc -l | tr -d ' ')" = 33

(
cd device
set -euo pipefail
test "$(uname -m)" = arm64
test "$(git rev-parse HEAD)" = d08f67e108e3a123ad42b42c308fbc417da20951
test "$(git -C drivers/ShengUfs rev-parse HEAD)" = d9cdb02ce0f9a601224612cbbc791dc71c101801
python3 -c "import tomllib"
P="$GITHUB_WORKSPACE/comparison/m20"
git apply --whitespace=nowarn "$P/board.diff"
python3 - <<'PY'
from pathlib import Path
for f in ['NativeUfs.cpp','RootCommands.h']:
    p=Path('drivers/ShengUfs')/f
    p.write_bytes(p.read_bytes().replace(b'\r\n',b'\n'))
PY
(cd drivers/ShengUfs && git apply --whitespace=nowarn -p3 "$P/storage.patch")
python3 - <<'PY'
from pathlib import Path
p=Path('drivers/ShengUfs/NativeUfs.cpp')
p.write_bytes(p.read_bytes().replace(b'\n',b'\r\n'))
PY
cp "$P"/sheng-macos-*.patch patches/xnu-12377/
python3 ../selector/tools/patch_unixnu_sheng.py . --partition-gib 128 --data-gib 104 --report "$RUNNER_TEMP/layout.json"
grep -F 'wanted[] = "unixnu";' drivers/ShengUfs/RootLayout.h
shasum -a 256 -c "$P/files.sha256"
clang -std=c11 -Wall -Wextra -Werror -O1 package/tests/battmgr_host.c package/ShengBattmgr.c -o "$RUNNER_TEMP/check-battery"
"$RUNNER_TEMP/check-battery"

)
brew install age dtc llvm lld cmake mtools ninja bison pkgconf rustup blacktop/tap/ipsw unifdef zstd openssl@3 glslang
LLVM_PREFIX=$(brew --prefix llvm)
LLD_PREFIX=$(brew --prefix lld)
BISON_PREFIX=$(brew --prefix bison)
# Keep Homebrew llvm OFF PATH so Xcode clang compiles XNU/macOS cleanly.
export PATH="$BISON_PREFIX/bin:$HOME/.cargo/bin:$PATH"
TOOLCHAIN_DIR="$(pwd)/uefi-toolchain"
mkdir -p "$TOOLCHAIN_DIR"
for name in clang llvm-lib llvm-rc llvm-nm llvm-objcopy; do
  ln -sf "$LLVM_PREFIX/bin/$name" "$TOOLCHAIN_DIR/$name"
done
ln -sf "$LLD_PREFIX/bin/lld-link" "$TOOLCHAIN_DIR/lld-link"
export CLANG_BIN="$TOOLCHAIN_DIR/"
export NATIVE_METAL_DIR="$PWD/NativeMetal" UNIXNU_NATIVEMETAL_DIR="$PWD/NativeMetal"
export PATH="$(brew --prefix rustup)/bin:$PATH"
RUST_CHANNEL="stable"
if [ -f "NativeMetal/rust-toolchain.toml" ]; then
  PARSED=$(python3 - <<'PY'
import tomllib
from pathlib import Path
tc = tomllib.loads(Path('NativeMetal/rust-toolchain.toml').read_text()).get('toolchain', {})
print(tc.get('channel', 'stable'))
PY
  )
  [ -n "$PARSED" ] && RUST_CHANNEL="$PARSED"
fi
rustup toolchain install "$RUST_CHANNEL" --profile minimal --component rust-src
rustup default "$RUST_CHANNEL"

# Fail fast, naming the tool, before building.
ok=1
for t in clang xcodebuild make git ninja cmake dtc fdtget fdtput aea compression_tool \
         mformat mcopy ipsw unifdef zstd; do
  command -v "$t" >/dev/null || { echo "missing tool: $t"; ok=0; }
done
for t in lld-link llvm-lib llvm-rc llvm-nm llvm-objcopy; do
  [ -x "$TOOLCHAIN_DIR/$t" ] || { echo "missing LLVM tool: $t"; ok=0; }
done
[ "$ok" = 1 ]

(
cd device
set -euo pipefail
umask 077
UNIXNU_UNIQUE_CHIP_ID="$(openssl rand -hex 4)"
UNIXNU_LAB_PASSWORD="$(openssl rand -hex 12)"
export UNIXNU_UNIQUE_CHIP_ID UNIXNU_LAB_PASSWORD
mkdir -p "$RUNNER_TEMP/output"
echo "$UNIXNU_LAB_PASSWORD" > "$RUNNER_TEMP/output/initial-password.txt"
echo "$UNIXNU_UNIQUE_CHIP_ID" > "$RUNNER_TEMP/output/installation-seed.txt"
bash scripts/package.sh --os macos --page-size 16k --ram 8gb --gpu-backend native --unixnu ../UniXNU --uefi ../uefi-sheng --init-data
)

RECIPIENT='age1pq1ajzv6xk8e9h5j4xg8jx3p5pmfpqxlfuh475vwhdzw58lmszafeq4g96q4gh3fwq7tgllqzzjrrvffkmpvljqsv0aurqvc6fl3ee8rlnhn0mzw2zcn2v0jj4t8umcdr8ccfr2x0arr0xda95dq5crgaecgqxw9zczssnwvyqcrtq22jf9qxqx8nrl6shy8gcaxqukax6jerazz2c0rj8ft92thr36zjdvphfwvpxlvyspufq5u6dhupyypdt6yw5rxwdkdnxpejktedy32c8k5gg9rf09pfmelpc2l4ypqj7jwfp25vd08u2m95ypcgnmfx864qv66hz5rk9ct8mj6xtm89sazhmcxjs6w7ptpk6jxe5mx34p30rs2jsu8q309d5gq7dc8eafrr5s4fzvlfk0plryzu6zh90qtpcvd8rk6smeu0qpcnyp94ac3v6hj4fnhfycwlky0tlm908zd8catppu38pwe6wq6trkd52l32fvt3fvljpvxmwxwtgu95v7vlmyuwd5mrrjd4mm4pg4j0n53w3q5jnwszgs5372cy06vlftxhuaqam8ks7ws9535uehptc7w9xwd9mucs7tr74p5n65wfseqfk5vqeyjymr6rptefurrhm8qpduv9xm4lpc77rvd40eswndxstd30ykccsa5nqth38fwfam92e4nfwwtzwpxemqdxx9c38pc7wtkcehafsrpuun6x6kca8csd9h2trgg4v9cvnfr5gjypqyxstmcgmag9wqg5umz27k5mfh4ydapz2ut9vs4avr40f3snujc2yzxgdtp7kr8rpcxvttyxeszd3g9w537j2qwjq2vfmjscl2hx2n2yrf5hrxpu3t8shec8dj29hfw5ld9ewr7kcp3694e4ts004d8fs72vmeugyv3nuk9hy4jv4h4swmryc9x2rmrt3x5uvrwy8q4xy895wqu6q25x8tjjfn0ytazp3y8ctz59j4vx9sr43wgd8a48xsh4kfngwqgjfpp2ecrfvkv5q06zttyp68we6ev890vpeshgg5z2evnspq56uhc5dnh94ahxt6z9g0wxumyshgy8fkwdgryulrzx93usardy0jy37lk8agkz5ka7uex4f3s8xe43k2yhzdyd4jv2wrjpdkxq2rghkxqyk3vakx5zpfpjsfy3tz5x27qlwg578jf2q2ktk85r0xshtxfdtv4w6pj7x8vzv28jl9yea2q6cvup6c9j2vuj6x06agzl54sdynx7jc83rz086t9a72xdk2v4ldlyx4te2f8scqdzgexfar82qwj6mtg44za8xgehlmk5alqkhmkcl9kfkvhq6xyq5q03ce3tr6epjml3mrcltj02g3rqg5svywvugthscnvtzruccjghkptj7sddd3p9ap84rgzhqux9jkt83z4z67yfp6z444al0vjhcurjp8r93epl90c3tpgp6e3npk9sxcm22ca2zjc04404sjsydjcm4wysxhtc9qf05pge6enzjqxlkv688l0ctcla9qxyrgw5dsnrhh2syj0qg42dj3cr3t5kfr2zknx46fpkdh8srhex2c930ahrfgn2mnhdexeepfu0mj0crwgang5w88evj08a5emzt5xvpmnf6jw7zkfzxgf2sthtg4twufnqyn2lzl67n95fdsyc5c5lg45tvdy2s3pkaxynw9ezqkfghryqmf79yh8ydtmg9x0hfsg2jjtwhgjqzgp2zdp3kpy7yk2987g3fp8sz69e3h9dsmvgqjeytzcx5cv63nefgk9t6y9krvwp93kqu85fpc9pjjwefvhgjynquajel5ulzgf2u7tj4avqxk0zavwy04t2mslgd7xt0zk9edwd9329mnecvugazvw6jr54dqd2vq8fxk0ttvkt6kd5jwkdfvrkef0shpfeny2qvztshtswnp'
set -euo pipefail
umask 077
D="$RUNNER_TEMP/output"
W="UniXNU/out/sheng/macos-27.3-26C5035r/sheng_macos"
test -s "$W/boot/boot-8gb.img"
test -s "$W/runtime/data.dbr"
cp "$W/boot/boot-8gb.img" "$W/runtime/data.dbr" "$RUNNER_TEMP/layout.json" "$D/"
if [ -f "$W/package.manifest.json" ]; then cp "$W/package.manifest.json" "$D/"; fi
if [ -f "$W/runtime/inputs.json" ]; then cp "$W/runtime/inputs.json" "$D/"; fi
( cd "$D"; shasum -a 256 ./* > SHA256SUMS )
tar -C "$D" -czf - . | age -r "$RECIPIENT" -o "$RUNNER_TEMP/sheng8.tar.gz.age"
shasum -a 256 "$RUNNER_TEMP/sheng8.tar.gz.age"

mkdir "$CM_BUILD_DIR/protected"
mv "$RUNNER_TEMP/sheng8.tar.gz.age" "$CM_BUILD_DIR/protected/"
cd "$CM_BUILD_DIR/protected"
shasum -a 256 sheng8.tar.gz.age > SHA256SUMS
shasum -a 256 -c SHA256SUMS
