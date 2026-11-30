# Hanna Fitness — Premium Gym Management

**Hanna Solutions** ka gym software (Android + Windows PC + iPhone/iPad). Matte black + gold premium design,
English / اردو, offline-first, aur **online sync (mobile + PC, multiple devices)**.

## Kya kya hai
- **Dashboard** — active members, aaj ki haazri, aaj ki kul aamdani (fees + counter), counter sale, stock alerts, jald khatam hone wali memberships, baqaya, munafa.
- **Members** — photo, Member ID (GM-0001), phone (contacts se), CNIC, timing (morning/evening/ladies), goal, trainer,
  blood group, emergency contact, notes. Search + filters (Active / Expiring / Expired / Dues / No plan / Inactive), CSV export.
- **Memberships / Packages** — Monthly, Quarterly, 6 Months, Yearly, Personal Training, Day Pass (badal sakte hain);
  admission fee, discount, advance renewal (pichhli khatam hote hi nayi shuru), freeze / extend, cancel.
- **Fees** — partial payment, baqaya hisaab, Cash / JazzCash / Easypaisa / Bank / Card, receipt (80mm print / PDF / WhatsApp).
- **Check-in** — Member ID / naam / phone likhein ya **QR member card** scan karein (USB / Bluetooth scanner); check-out;
  expired / baqaya par foran warning + Renew.
- **Member ID card** — ATM card size PDF, photo + QR code.
- **Reminders** — expiring / expired / dues / **salgirah (7 din)** / **ghair-haazir** (X din se nahi aaya, Settings se) ki list,
  ek tap par tayyar WhatsApp message (Settings se message badlein). Dashboard par aaj ke kaam ke cards.
- **Enquiries / Leads** — walk-in, Facebook, Instagram, referral; follow-up tareekh, WhatsApp follow-up, "Member banao"
  (form khud bhar jata hai), mahine ki report mein conversion %.
- **Workout & diet plan** — member profile mein templates se plan, print / WhatsApp.
- **Check-in guard** — expired / bina plan / inactive member par tasdeeq (Settings se on/off).
- **Counter / Shop** — protein, mass gainer, creatine, drinks, shakes, accessories, apparel, services (locker, steam,
  diet plan) aur combo deals. Tez bill (tiles / search / **barcode scanner**), **scoop / serving sale** (dabba khol kar
  shake), discount, Cash / JazzCash / Easypaisa, **member ke account mein udhaar** (fees ke baqaye ke saath), bill print /
  PDF / WhatsApp, bill cancel (stock wapas).
- **Stock** — maal aaya (purchase: qty, khareed qeemat, supplier, **expiry date**), stock adjust, kam-stock aur
  expiry alerts (FIFO), stock ki mallyat, har product ki history. Stock harkat se ginta hai — kai devices par bhi kabhi ghalat nahi.
- **Counter reports** — aaj / hafta / mahina sale, naqad vs udhaar, munafa, best sellers, CSV.
- **Trainers** — salary, PT commission %, assigned members; **Pay** button se salary / commission seedha kharchon mein.
- **Din band (Day close)** — Fees screen par: fees method-wise + counter naqad − kharche − khareed = galle mein kitna, share / copy.
- **Expenses** — rent, bijli, salaries, equipment… mahine ke hisaab se.
- **Reports** — fees + counter aamdani, kharche + stock khareed, net profit, 6 mahine ka chart, counter munafa, plan / payment method / expense breakdown.
- **Advance** — member ne zyada diya ho to profile par "Advance" dikhta hai.
- **Body progress** — weight, body fat, chest, waist, arms, thigh, BMI.
- **License** — 14 din muft trial; phir Hanna Solutions ki license key (Monthly / 3 / 6 Months / Yearly / Lifetime),
  har device ki apni **Device ID** par. Offline chalta hai (Ed25519 signature — naqli key nahi ban sakti), khatam hone
  se 7 din pehle warning, 3 din mohlat, phir sirf license screen (data mehfooz, backup wahan se). Phone ki tareekh
  peeche karne se trial lamba nahi hota. Key banane ka page aur private key repo mein NAHI hain.
- **Staff logins** — Owner / Manager / Reception roles, fingerprint login + app lock.
- **App update** — naya version aaye to app khud batati hai; mobile par 1 tap, PC par khud install (docs/UPDATES.md).
- **Backup** — roz khud-kaar backup (7 din), Export / Restore file.
- **PC (Windows) ki tayyari** (Hanna Installment wale fixes) — PC par sync Firebase ke C++ plugin ke baghair
  (seedha REST: app sync ke dauran kabhi nahi girti), sync se pehle ghadi ki jaanch (tareekh ghalat ho to sync ruk
  jati hai, data kharab nahi hota), window ki jagah / size yaad, dashboard do columns mein, members 2-3 columns mein,
  forms beech mein (khinchte nahi), Settings > **Yeh computer**: backup ki doosri copy D: / USB folder mein (30 din).
- **Online sync** — Firebase Firestore; har phone / PC par same Gym Code => sab devices par ek hi data. Internet na ho
  to bhi poori app chalti hai; net aate hi khud sync.

## Build (GitHub Actions)
1. GitHub par **naya repo** banayein (maslan `Hanna-Fitness`), default branch `main`.
2. Is folder ka sab kuch (`.github` samait) repo mein push / upload karein.
3. Actions > **Build** khud chalega: `android-apk`, `android-aab`, `windows-build` (exe + installer), `ios-build`.
4. Android signing: repo Secrets mein `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_PASSWORD` (Hanna POS wale hi chal jayenge).
5. Pehli build ke baad Actions se artifact **`pubspec-lock`** download kar ke `pubspec.lock` repo ke root mein commit karein
   (is ke baad har build bilkul same package versions se banegi).

App ID: `com.hannasolutions.fitness` (Hanna POS ke saath alag install hoti hai). App ka naam: `lib/app_info.dart`,
`tools/android_fix.sh`, `.github/workflows/build.yml`.

## Online sync setup (ek dafa)
1. console.firebase.google.com par naya project.
2. **Firestore Database** > Create > **Rules** mein `firebase/firestore.rules` paste > Publish.
3. **Authentication** > Sign-in method > **Anonymous** ON.
4. Project settings > Android app add karein (`com.hannasolutions.fitness`) > `google-services.json` download.
5. Har phone / PC: More > Settings > **Cloud sync setup** > JSON paste > wahi **Gym Code** (🎲 se mazboot) > Save & Sync.
   Wahan **Device ID** dikhegi (copy button).
6. Firebase Console > Firestore Database > collection **gym_members** > Add document (har device ke liye ek dafa):
   - Document ID = us device ki **Device ID**
   - field `gym` (string) = Gym Code (bilkul wahi, bade harf)
   - field `name` (string) = "Reception phone" waghera (ikhtiyari)
   - malik ke phone par field `owner` (boolean) = **true** (app se devices dekh / hata sakta hai)
   - baqi devices par field `access` (string) = `manager` ya `reception` (na likha ho to **reception**). Device ki hadd
     se upar koi login kaam nahi karta (reception wale tablet par owner ka login bhi reception jitna). Tafseel:
     `docs/SECURITY_ROLES.md`.
7. Device par dobara Sync. Tafseel: `docs/CLOUD_SYNC_SETUP.md`.

### Sync kam se kam quota mein
- Har push ke saath ek chhota nishan (`gyms/<code>/_state/tables`). Doosre devices pehle sirf yeh **1 doc** parhte
  hain; jis table mein kuch naya ho sirf wahi. Kuch naya na ho to poori sync ≈ 1 read (pehle ~22).
- Device add hai ya nahi: 6 ghante mein ek dafa (har sync par nahi). Sab tables ki hifazati jaanch bhi 6 ghante mein.
- Online Sync > **Sync speed** (har device alag): Fast (2 min) · Normal (5 min) · Saver (15 min) · Manual.
  App peeche ho to auto sync nahi. Apni entries thori der ruk kar ek saath jati hain.
- Wahin "is device ne aaj kitne reads / writes" dikhte hain (free: sab devices mil kar 50,000 reads + 20,000 writes roz).

### Hifazat (Hanna Installment wala tareeqa)
- App khud `gym_members` nahi likh sakti — Firebase file aur Gym Code kisi ke paas hon tab bhi jab tak malik Console
  mein us ki Device ID add na kare, kuch nahi khulta.
- Gum phone / chhor jane wala staff: Console se us ka `gym_members` document delete (ya owner phone > Cloud sync setup >
  Devices > Remove).
- Rules publish karne se **pehle** har device ka document bana lein.

### Biometric machine (ZKTeco) — More > Biometric Machine
- K40, MB160, F18, SpeedFace waghera (port 4370). Machine aur PC / phone ek hi Wi-Fi / router par; machine ko
  mustaqil IP dein (Menu > Comm > Ethernet). App mein IP > Test > **Read machine now**.
- Member ki machine wali User ID = member code ka number (GM-0012 → 12). Mukhtalif ho to "Unknown IDs" se jor dein.
- **Send members to machine**: naam + ID machine par chale jate hain; phir machine par sirf finger / face enroll.
- Din ka pehla punch = check-in, aakhri (10+ min baad) = check-out. Dobara parhna mehfooz.
- Auto: reception PC par "khud parhe" on (har 2 / 5 / 10 / 30 min) — sirf EK device par.
- USB: machine se AttLog download > "Import USB file".
- Aaj aaye magar membership khatam: parhne ke baad naam dikhte hain. (Machine ka darwaza khud band nahi hota.)

### Hisaab kitaab (More > Accounts)
- **Daily Summary** (aaj ya koi bhi din): sale, sale return, fees, refund, kharche, khareed, munafa, galle mein kitna
  (Cash / JazzCash / Bank alag), haazri — WhatsApp par share.
- **Profit & Loss** (mahina / saal / tareekhein): aamdani (fees + counter − return) − bike maal ki lagat − kharche.
- **Balance Sheet** (kisi tareekh tak): naqad / bank, stock (khareed qeemat), members ka baqaya, advance, owner ka
  sarmaya, munafa, suppliers ka dena — hamesha barabar (jaanch ka nishan).
- **Sale return:** bill kholein > "Maal wapas" — qty, naqad wapas, stock mein wapas ya kharab.
- **Purchase return:** product > "Purchase return" ya Accounts > Purchases.
- **Suppliers (dena / payable):** khareed par supplier chunein, "Udhaar par" on karke jitna abhi diya likhein.
  Supplier ka khata (har khareed / return / payment, baqi), **Pay** button, WhatsApp par khata. Balance Sheet mein
  "Suppliers ka dena". Purchase return par supplier naqad de ya udhaar mein kaat de.
- **Cash Book (owner):** opening cash, owner ne paisa daala / nikaala (yeh kharcha / aamdani nahi).

### Staff, audit, refund
- Reception: members, check-in, fees, counter. Manager: + refund, kharche, stock; delete / void sirf aaj ka.
  Owner: sab kuch + purani entries + **Audit Log** (More > Audit Log: kis ne kab kya mitaya / wapas kiya).
- Refund: member profile > payment > ⋮ > **Refund** (wajah zaroori) — alag manfi entry, asal payment wesi hi; chahein to
  membership fee bhi kam. Delete sirf ghalat entry ke liye.
- 5 ghalat password ke baad login kuch der ke liye band (30 sec se 10 min).
- Report: **Munafa** = fees + counter ka munafa − kharche; **Cash** (galla) alag.
- App update se pehle database ki copy khud ban jati hai (`pre_upgrade/`).

## Folder
- `lib/db` — SQLite (har table sync-ready: id, updated_at, deleted, dirty)
- `lib/sync/gym_sync.dart` — Firestore push / pull
- `lib/screens` — saari screens; `lib/widgets/ui.dart` — premium design parts
- `app_icon/` — Hanna Fitness icon (SVG + Android / iOS PNG); `windows_assets/app_icon.ico`
