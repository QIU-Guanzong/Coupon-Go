# Coupon!Go Source Workspace Guidelines

> Full workspace guide lives at `../CLAUDE.md` and skill `~/.agents/skills/coupongo-ops/SKILL.md`.
> Design context for `impeccable-design-suite` lives at `./.impeccable.md`.

## Quick Reference
- **Flutter SDK**: `/Users/c-gavin.yau/Library/Developer/flutter-3.35.7/bin/flutter`
- **Local Excluded Files (Never stage/commit)**: `apps/mobile/ios/Flutter/*`, `apps/mobile/ios/Podfile`, `apps/api/uploads/`
- **Backend Tests**: run isolated per group (`apps/api/tests/test_qbot_recommendations.py`, `tests/test_coupon_gifts.py`, `tests/test_m1_scheduler.py`, `infra/public-preview/test_public_api.py`, `infra/interactive-trial/test_trial_api.py`) — avoid mixing `test_public_api.py` (read-only engine listener) in the same pytest process as write-mode DB tests.
- **Release Build**: `./scripts/build_release_bundles.sh --unified-trial --skip-tests`
- **GCP IAP Deploy**: `./scripts/deploy_remote_release.sh deploy --gcp-iap --restart-services`
- **GCP IAP Status / Rollback**: `./scripts/deploy_remote_release.sh status --gcp-iap` / `rollback --gcp-iap --restart-services`
- **Live 12-Point Audit**: `/Users/c-gavin.yau/.agents/skills/coupongo-ops/scripts/coupongo-live-audit.sh`
