# Demo music alternatives — 23 October 2026

**Retention update, 2 December 2026:** after the owner selected funk, the eight generated MP3/MP4 previews were removed from the current tree. The selected `site/assets/video/kat-ios-demo.mp4` and synthesis source remain. Paths, hashes and checks below describe the historical comparison, not files currently retained. Recreate previews in ignored storage using the [generator instructions](../../scripts/publication/demo/README.md); the prior revision `db7bd174741ae4b7a740900645da5478b0243d4b` retains the exact exports.

Two additional original synthesized arrangements for selection. The currently selected landing-page video is unchanged. Both alternatives use exactly the same compressed video stream, duration 33.478 s, and no subtitle tracks. Music contains no external samples or recordings; composition and synthesis source are part of the repository under its license.

- **Playful:** D-major plucked strings, warm bass, light brushed rhythm, sparse breaks and a resolving ending.
- **Airy:** slower F-major/Lydian harmony, sustained soft pads, bell answers, spacious echoes; no percussion.

Files: `site/assets/video/options/{playful,airy}.{mp3,mp4}`. MP3s are standalone music previews; MP4s let the owner assess the same arrangements with the montage. Neither option is selected automatically. Generation: `scripts/publication/demo/music_options.py --video <current-video> --work <ignored-directory> --output <options-directory>` (NumPy + FFmpeg).

Checks: both MP4s and MP3s decode fully; compressed video SHA-256 matches the selected video in both cases. Music uses fade-in/out, target −27 dBFS RMS and a −6 dBFS peak ceiling before encoding. Musical preference remains for owner selection. No physical-device/app/model changes, deployment, push or Store action.

Export metadata:

```json
[
  {
    "name": "playful",
    "videoBytes": 1331062,
    "sha256": "59a80dff71c4a689dc3334bcca2197c4e4eb19b93758717d4801f74200828c1f"
  },
  {
    "name": "airy",
    "videoBytes": 1334973,
    "sha256": "e80e67faa9d9062f2a20bae8f0ef63e8e064379661baa2bb33c3d07d3bbbb699"
  }
]
```

## Two further styles and muted playback

Added **funk** (syncopated electric keys, active bass, swung hi-hat and fills) and **electronic** (warm downtempo synths, restrained pulse, open middle section). Both retain the 33.478 s picture; MP3 previews are beside the MP4 alternatives. Current soundtrack selection is unchanged. Generator supports `--styles funk electronic`; no external music assets.

Both exports and audio previews decode fully; compressed video hashes equal the selected original. The website now declares `muted` without autoplay. Browser check: initial `muted=true`, playback starts muted, native speaker-button click changes it to false while playback continues. Page notes are updated in four languages. Documentation parity and JavaScript syntax pass. No push/deployment/Store action.

[
  {
    "name": "funk",
    "bytes": 1328461,
    "sha256": "a9def134b1b3accd60eaab488d5175629493ff6fbb9d90cca7a2c745a3f5d49e"
  },
  {
    "name": "electronic",
    "bytes": 1349165,
    "sha256": "ada7530697e77fe38d5a1a57034216b307655f108d5c2a56437da49cf025769b"
  }
]
