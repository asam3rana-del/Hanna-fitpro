# Hanna Fitness — Staff and Device Security

## Staff roles inside the app

- **Owner / Admin:** all app functions, staff accounts, settings, reports, historical edits and device administration.
- **Manager:** daily operations, expenses, stock, refunds and management reports; cannot manage staff accounts or gym settings. Existing repository checks still limit deletion/voiding of old records.
- **Reception:** member registration, membership creation, attendance, fee collection, measurements, enquiries, notes and counter sales. Cannot manage staff/settings, expenses, stock purchases/adjustments, refunds, returns, deletes or reports.

The permission check now runs at the central `GymDb` / `GymTx` write boundary as well as the existing screens and repositories. Audit rows are append-only through normal app writes. First-run setup permits only the initial settings/plans and creation of the first admin account while no account exists.

## Firebase device access

Create `gym_members/<Firebase anonymous UID>` in Firestore for each approved device:

| Device | Fields |
|---|---|
| Owner phone/PC | `gym` (string), `name` (string), `owner` (boolean) = `true` |
| Manager phone/PC | `gym` (string), `name` (string), `access` (string) = `manager` |
| Reception phone/PC | `gym` (string), `name` (string), `access` (string) = `reception` |

If `access` is missing, rules treat the device as **reception**. Publish `firebase/firestore.rules` after updating the project. The app reads this approved device policy and caps the signed-in local role accordingly: an admin account on a reception device is treated as reception; an admin account on a manager device is treated as manager. The owner device (`owner: true`) is the only device allowed to publish staff-account and gym-setting changes.

**Important limitation:** Firebase authenticates the device UID, not the local staff username. Device-level Firestore rules and the in-app local role gate work together. Do not give a reception-only device the owner's Firebase UID or owner flag. Do not share owner credentials with reception staff. A modified/rooted client or direct local database tampering is outside the protection of client-side checks; production deployments needing adversarial staff isolation should move sensitive writes behind trusted server-side functions and use per-person authenticated identities.

## Deployment checklist

1. Back up the live database before updating the app or rules.
2. Mark exactly one owner device with `owner: true`.
3. Set every other approved device explicitly to `access: manager` or `access: reception`.
4. Publish `firebase/firestore.rules`.
5. Sync each device and verify its effective role after login (log out/in after changing a device's access level).
6. Test reception denial for staff/settings, expenses, purchases, stock adjustment, refund, sale return, delete and reports.
7. Test manager access and verify owner-only staff/settings changes sync only from the owner device.
8. Run `flutter analyze`, `flutter test`, and Firebase Emulator rule tests before live use.
