## Images, fonts, audio and video no longer block a push

- The push gate counted every picture and font as production code, so three new images demanded a cross-model review
  that no reviewer can do. `pg_is_production` (and its Python twin) now leaves these extensions out. SVG, PDF,
  archives, wasm and programs still count.
- `write-review-artifact.sh` refused a whole range because of one changed image. It now leaves a binary the gate does
  not count out of `files:` and names it in a new `not-reviewed:` line. Every other changed binary is still refused, and so is
  text saved under an image name. A range of such binaries only is told that it needs no artifact.
