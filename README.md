# OSSIA/sdk
SDK files for building ossia score and related projects dependencies: FFMPEG, OpenSSL, etc...

The dependencies are built statically on every platform and very up-to-date

- Clang / LLVM with libs
- Qt
- FFMPEG
- Faust
- PortAudio
- FFTW
- JACK
- SDL

The compression, TLS, image and font library release pins live in
[`common/versions.sh`](common/versions.sh). The Linux and Windows SDKs use
zlib-ng in zlib compatibility mode (`libz`), not upstream zlib. When adding
a core dependency, include its pin and recipe in the
[core cache key](.github/actions/core-hash/action.yml) so CI rebuilds the SDK.

## Dependency updates

[Renovate](renovate.json5) checks SDK pins on Mondays. To track a new upstream
release, put a `# renovate: datasource=github-tags depName=owner/repo` comment
immediately above its `export` in `common/versions.sh`. For a commit, use
`datasource=git-refs depName=owner/repo branch=main` and a full SHA. Keep the
core cache key in sync when adding build inputs.

The three Qt pins follow `6.12` together. Review the Gerrit picks and local
patches before merging. Boost and DXC updates require dashboard approval and
manual verification of the archive checksum or matching Windows ZIP.

Leave modified forks, Emscripten, SVT-JPEG-XS, ONNX Runtime, NVIDIA codec
headers and Faust unannotated. x264 and x265 are unmodified mirrors, so we
track their upstreams. The ASIO ZIP is locked to the version PortAudio accepts.
