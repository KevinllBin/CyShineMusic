# Apple Music stream bridge

Uses the user's 聆澜 (Ceru) card to fetch per-track Temari templates, reads HLS byte
ranges, decrypts samples locally, and exposes a seekable M4A on `127.0.0.1` for
the existing BASS player and download service. The card is never part of the
loopback URL, CDN requests, persisted track metadata, or error diagnostics.

Each caller owns a session. Release cancels pending preparation, closes sample
decryptors and drops the bounded (24 MiB) fragment cache. The virtual MP4 has a
complete sample index, so a seek can fetch its target fragment immediately.
The bridge works in a Flutter engine without an Android Activity.

## Upstream sources

The four Android `libtemari.so` files are built directly from the unmodified
Temari 0.3.1 Rust crate at commit `85c67622adb339142a1dc22841a09e0b81373694`.
WorldObservationLog/Temari is now hosted under SyngUp. See `LICENSE.temari` and the
[pinned upstream source](https://github.com/SyngUp/Temari/tree/85c67622adb339142a1dc22841a09e0b81373694).

The build uses upstream's Rust 1.97.1 and Android NDK 28.2.13676358.
Run `cargo build --lib --release --locked --target <target>` with the NDK API 24
Clang linker for each target. The linker option `-Wl,-z,max-page-size=<bytes>`
sets the ELF load alignment listed below.

| Android ABI | Rust target | ELF load alignment (bytes) |
| --- | --- | ---: |
| arm64-v8a | aarch64-linux-android | 16384 |
| armeabi-v7a | armv7-linux-androideabi | 4096 |
| x86 | i686-linux-android | 4096 |
| x86_64 | x86_64-linux-android | 16384 |

The MP4 parser, sample reconstruction, indexing, virtual reader and JNI adapter
are adapted from ikunshare/kunyin at commit `a76f2f353be1508bc92ac68654a27885709c0dbe`.
See `LICENSE.kunyin` and the [archived source at that commit](https://github.com/pingkai/kunyin/tree/a76f2f353be1508bc92ac68654a27885709c0dbe).

## Verification

The JVM tests exercise HLS key rotation and HTTP byte ranges. The live test is
opt-in and requires the `ceruAppleMusicTestCardFile` and `appleMusicTestOutputDir`
Gradle properties. Host JNI libraries built from the same sources can be
selected with `appleNativeTestDir`. No credentials or templates are stored in
test fixtures. Normal tests skip live service access.
