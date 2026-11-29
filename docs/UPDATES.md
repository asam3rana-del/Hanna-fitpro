# Hanna Fitness — customers ko update (app ke andar)

App har 6 ghante mein ek dafa (internet ho to) public file dekhti hai:
`https://raw.githubusercontent.com/asam3rana-del/hanna-updates/main/fitness.json` (`AppInfo.updateUrl`).
Wahan naya build ho to "Naya update aa gaya hai" dialog. Settings > **App update > Check for update** se haath se bhi.

- **Mobile:** "Update now" = APK app ke andar download, phir Android ka "Update" parda (1 tap). Purani app ke upar —
  data aur license wahi. Pehli dafa Android "Is source se install ki ijazat" poochega: Allow.
- **PC:** Setup khud download, sha256 milata hai, chup chaap install, app khud dobara khulti hai.

Yeh wahi `hanna-updates` repo hai jo Hanna Installment use karta hai — Fitness ki file alag (`fitness.json`) aur
releases alag (`fitness-<build>`), is liye dono apps ek doosre ko nahi chhooteen.

## Ek dafa (setup)
1. `hanna-updates` public repo pehle se hai (Installment wala). Na ho to banayein (Add a README tick).
2. GitHub > Settings > Developer settings > Fine-grained tokens: Installment wala token hi chal jayega agar us mein
   `hanna-updates` > Contents: Read and write hai.
3. **hanna-fitpro** repo > Settings > Secrets and variables > Actions > New secret: `UPDATES_TOKEN` = wahi token.

## Har naye update par
Actions > Build > **Run workflow** > **publish_update** tick + notes likhein > Run.
Green hone par release `fitness-<run>` aur `fitness.json` khud ban jate hain; 6 ghante ke andar sab customers ko dialog.
Naya code pehle apne phone / PC par test karein, phir tick wala run chalayein.

## Zaroori update
`fitness.json` mein `"min_build": 31` likhein to 31 se purani app par dialog band nahi hota. Aam taur par 0.

## Hifazat
- Sirf `https://` link chalta hai; sha256 na mile to install nahi.
- Android sirf usi keystore se sign hui APK ko update maanta hai — keystore kabhi na badlein.
- Purani (is feature se pehle wali) app mein update check nahi — un customers ko ek dafa APK haath se dena hoga.
- Local / bina CI build (build 0) par auto check band.
