## Summary

Briefly describe what this PR changes and why.

## Related Issue / Discussion

Closes #

## Verification Checklist

- [ ] `cd Packages/EdgePadCore && swift test` passes with zero failures.
- [ ] `./scripts/run_tests.sh` passes locally on macOS (if app-layer code changed).
- [ ] All user-facing strings are localized across all 8 supported languages (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`).
- [ ] Zero third-party runtime dependencies added and zero personal identifiers/Team IDs committed.
- [ ] Preserves Swift 6 strict concurrency and zero heap allocations on the 120Hz HID hot path.
