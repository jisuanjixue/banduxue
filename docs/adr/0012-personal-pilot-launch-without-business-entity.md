---
status: accepted
---

# Personal-Entity Pilot Launch Boundaries (OpenID Binding, Experience Version, Optional Service Account)

During the initial 8-student, 2-tutor real-world pilot, the team does not yet hold a registered business entity (营业执照), which blocks WeChat's `getPhoneNumber` API, verified Service Account template pushes, and enterprise SMS signatures. We will launch the pilot on a **personal-entity Mini Program Experience Version (体验版)** using **real `wx.login()` OpenID binding** (admin activation via configured whitelist/secret; tutors and parents bind their real `openid` upon opening an invite card and auto-sign-in thereafter), keep **Alibaba Cloud OSS private bucket (`private_s3`)** from day one per ADR-0003, and treat **Service Account template pushes as a graceful no-op** when `WECHAT_SERVICE_APP_ID` is unset (relying on in-app Mini Program share cards in WeChat groups). Once a business entity and WeChat verification are obtained, the same `User` records transition seamlessly to official `getPhoneNumber` login and Service Account pushes without data migration.

## Considered Options

- **Wait for business license & full WeChat certification before piloting**: avoids adding a temporary OpenID pilot login seam, but delays real-world feedback from the first 8 families by weeks.
- **SMS OTP login for personal Mini Program**: rejected because mainland China SMS signatures (e.g. Alibaba Cloud SMS) also require a registered business entity.

## Consequences

- **Required small code seam before pilot deploy**:
  1. Add a pilot `wx.login()` OpenID sign-in & invite-claim path in `Identity` / `WechatGateway` (gated by an explicit env flag such as `PILOT_OPENID_AUTH_ENABLED=true`, disabled in full enterprise mode) so `User#wechat_openid` binds directly without calling `getuserphonenumber`.
  2. Ensure `WechatGateway::LiveAdapter#send_template_message` (or `Notifications::WechatNotifier`) skips cleanly without raising errors when `WECHAT_SERVICE_APP_ID` / `WECHAT_SERVICE_APP_SECRET` are blank.
- **Zero storage migration later**: using `private_s3` (OSS private bucket) immediately preserves ADR-0003 minor-media privacy and avoids migrating local disk files when scaling up.
- **Easy future sunset**: when enterprise certification completes, flip `PILOT_OPENID_AUTH_ENABLED=false` and configure `WECHAT_SERVICE_*`; existing pilot `User` rows already carry real `wechat_openid` and normalized `phone_number`.
