# Changelog

Notable changes to SpeakCrate are documented here.

## 2026-11-30

### Fixed

- Preserve the original deployment or upgrade classification when
  retrying a failed anonymous usage report on a later startup.

## 2026-11-15

Release: `2026.11.1`

### Added

- Accept mounted secret files through `KOKORO_API_KEY_FILE` with explicit source-conflict and file validation.
- Keep file-sourced auth keys out of persistent key files and report the active startup key through management helpers.

### Compatibility

- Configure another source before removing file mode; without a direct/saved key, existing volumes can resume legacy no-auth behavior.
- Rotation applies at startup. Existing direct/generated credentials and volumes remain supported; older images require an older supported credential source.

## 2026-10-24

Release: `2026.10.2`

### Fixed

- Fixed ARM64 CPU image startup by installing CPU-only PyTorch wheels.

## 2026-10-24

Release: `2026.10.1`

### Changed

- Established the first tagged source release. Docker images continue to update
  independently through existing moving tags.

## 2026-10-13

### Fixed

- Fixed Colab demo setup on Python runtimes incompatible with Kokoro by
  using a Python 3.12 server environment, installing required language
  dependencies and reporting server startup failures.

## 2026-10-07

### Changed

- Rebranded as SpeakCrate (formerly `docker-kokoro`); the Docker image name
  remains `hwdsl2/kokoro-server`.

## 2026-07-09

### Added

- Added anonymous aggregate deployment/upgrade counts. Opt out with
  `KOKORO_DISABLE_USAGE_COUNTS=1`.

## 2026-06-25

### Fixed

- Fixed WAV output over server-sent events: the stream now contains one WAV
  header followed by PCM audio, rather than a separate WAV file per chunk.

## 2026-06-21

### Changed

- Added voice objects with an `id` field and more OpenAI voice aliases.
  Unknown voices now return an error instead of silently using the default.

### Fixed

- Corrected `pcm` output to signed 16-bit little-endian audio at 24 kHz mono,
  replacing the previous float32 output.

## 2026-06-20

### Added

- Added automatic API-key generation by default for fresh installs with
  persistent storage. Retrieve the key with `kokoro_manage --getkey`.
  Existing volumes without a key retain their previous authentication behavior.

## 2026-05-07

### Added

- Added OpenAI-compatible speech streaming over server-sent events.

## Earlier notable changes

- Added an OpenAI-compatible speech API with voice selection, speed and volume
  controls, and multiple audio formats.
- Added multilingual synthesis, audio streaming, persistent model caching,
  and NVIDIA CUDA images.
