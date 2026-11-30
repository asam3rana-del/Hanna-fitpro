# Hanna Fitness — Cloud sync aur device add karna (Hanna Installment wala tareeqa)

## Ek dafa: Firebase project
1. console.firebase.google.com > naya project (Analytics off).
2. Build > Firestore Database > Create (location: asia-south1 Mumbai, Production mode).
3. Build > Authentication > Sign-in method > **Anonymous** > Enable.
4. Project settings > Add app > Android, package `com.hannasolutions.fitness` > `google-services.json` download.

## Har naye device par (phone ya PC)
1. App > More > Settings > **Cloud sync setup** > google-services.json ka text paste > **Gym Code** (har device par
   bilkul ek jaisa) > **Save & Sync**.
2. "Security" mein **Device ID** dikhegi > copy karein (na dikhe to "ID lein" — internet chahiye).
3. Firebase Console > Firestore Database > **gym_members** collection (pehli dafa "Start collection") > **Add document**:
   | Field | Type | Value |
   |---|---|---|
   | Document ID | — | copy ki hui Device ID |
   | `gym` | string | Gym Code, maslan `GYM-7KQ2-M9XA` |
   | `name` | string | `Reception phone` (ikhtiyari) |
   | `owner` | boolean | `true` sirf malik ke phone par |
4. Device par dobara **Sync**. "Synced ✓" aa jaye to ho gaya.

## Rules
- `firebase/firestore.rules` ka poora text Firestore > Rules mein paste > Publish.
- Publish se **pehle** sab devices ke `gym_members` documents bana lein, warna un ki sync ruk jayegi.

## Kab dobara document banana parta hai
- App uninstall / "Clear data" / naya phone: naya Device ID banta hai — naya document banayein (purana delete).
- Device hatana: us ka document delete (ya owner phone > Cloud sync setup > Devices > Remove).

## "Not added" / permission-denied aaye to
1. Cloud sync setup mein Device ID dobara copy karein.
2. Console > gym_members: document ID bilkul wahi? field `gym` (string, Gym Code bilkul wahi, koi space nahi)?
3. owner field **boolean** ho (string "true" nahi chalega).
4. App mein Sync dabayein.
