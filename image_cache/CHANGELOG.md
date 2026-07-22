## 0.1.2

- Probe the CDN response before speculative image prefetching.
- Keep visible images working while WebP derivatives are unavailable, without
  downloading the remaining navigation window.
- Enable prefetching automatically when a later visible response confirms WebP.

## 0.1.1

- Normalize Bunny derivative keys by removing URL fragments.
- Verify deterministic URLs and disk reuse with automated tests.

## 0.1.0

- Add persistent feed image storage, `ImageProvider`, LRU limits, and the
  Gobely image navigation-window coordinator.
