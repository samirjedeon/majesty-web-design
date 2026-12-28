# OnlyUs

A private iPhone app for exactly two people. Native Swift and SwiftUI, with a small Firebase backend.

- `App/` – the app (SwiftUI, AlarmKit, push, haptics, audio)
- `Widgets/` – Home Screen and Lock Screen widgets
- `NotificationService/` – confirms delivery the instant a push lands
- `Shared/` – code used by the app and its extensions
- `firebase/` – security rules, Cloud Functions, and their tests
- `project.yml` – the Xcode project is generated from this in the cloud (XcodeGen)
- `../.github/workflows/` – cloud Mac builds: a compile check and a TestFlight upload

Requires iOS 26 or later on both iPhones (AlarmKit does not exist before iOS 26).

---

## What each feature really does

| Feature | How it works |
| --- | --- |
| Scheduled wake-up alarm | You pick a time for her. Her iPhone arms a real AlarmKit alarm. Once her row says **Scheduled**, iOS itself rings it: through Silent, through Focus, with no signal, with the app closed. |
| Wake now | Sends a Time Sensitive push with a 28-second alarm sound. If her app is open it rings full screen, loudly, regardless of the Silent switch. If iOS gives the app background time, it also arms an AlarmKit alarm a few seconds out. |
| "I'm Awake" | A button on the ringing alarm itself (and in the app). It stops the alarm and notifies the sender. |
| Alarm states | **Sent** (saved) → **Delivered** (her iPhone confirmed receipt) → **Scheduled** (armed on her iPhone) → **Ringing** → **Awake**. Also **Missed**, **Cancelled**, **Not allowed**. Each is only shown when it actually happened. |
| Love buttons | Eight buttons, each with its own particle animation, Core Haptics pattern, sound and notification. If she is in the app it plays full screen with "Send one back". |
| Live heartbeat | Press and hold the heart. If she is in the app she feels each beat as a haptic. If you both hold at once, both phones play the synchronised animation. If she is not in the app she gets a notification. |
| Connection | 8-character invitation code. She enters it, you approve her by name, then the code is destroyed. A third person can never join. |
| Controls | Each person can pause everything, turn off wake-ups, turn off heartbeats, or receive love taps silently. Enforced on the server. Disconnect deletes all shared data for both. |
| Also | Countdown, shared photo memories, voice notes, a daily note for each other, full history, "is here with you" live indicator, two widgets (Home Screen small/medium, Lock Screen circular/rectangular/inline). |

## Honest limitations

These come from iOS, not from shortcuts in the code.

1. **Nobody can force an iPhone to ring instantly through Silent from another phone.** The only push that always overrides Silent and Focus is a Critical Alert, which needs a special entitlement Apple grants for health, safety and security apps. A personal app will not get it. So:
   - **Scheduled alarms are the dependable path.** After her phone shows *Scheduled*, ringing is guaranteed by iOS.
   - **Wake now is best effort.** It is loud if her phone is not on Silent, or if the app is open, or if iOS wakes the app in the background to arm AlarmKit. iOS does not promise that background wake. If she has force-quit the app from the app switcher, iOS will not wake it at all, and she only gets the notification.
2. **A scheduled alarm must reach her phone before it can be armed.** If her phone is off or offline until after the alarm time, it shows *Missed*. Set alarms the evening before, and check for *Scheduled*.
3. **She must allow alarms once** (the app asks). Until she does, alarms stop at *Delivered* and her Wake tab shows an "Allow alarms" card.
4. **Recorded voice as the alarm sound is not reliable in iOS.** Apple documents custom sounds from the app's `Library/Sounds` folder, which is what this uses, but developers report iOS sometimes falling back to the default sound. The voice message always plays when she taps *Open* on the alarm or the play button in the app.
5. **"Ringing" is only reported when her app is running** at that moment. Otherwise the tracker goes from *Scheduled* straight to *Awake*.
6. **A cancelled alarm is cancelled on her phone only when the cancel message reaches it.**
7. **Widgets refresh when the app runs or a push wakes it.** iOS budgets widget refreshes, so a widget can lag a new love tap by a while. The day count rolls over on its own.
8. **The invitation link (`onlyus://join?code=…`) only opens the app when tapped in apps that allow custom links.** The code itself always works.
9. **The heartbeat travels over the internet**, so the two phones are in sync to within a fraction of a second, not to the millisecond.

## What has and has not been tested

- **Tested:** the backend. `firebase/tests` runs 85 checks against the Firestore emulator: 55 on the security rules (strangers locked out, no third member, no forged senders, no faked "awake") and 30 on pairing, pause enforcement, delivery receipts and disconnect. All pass.
- **Not yet compiled:** the Swift code was written without access to a Mac. The first thing to do is run the **OnlyUs · build check** workflow, which compiles it on a cloud Mac and lists any errors with file and line. Expect a round or two of small fixes, most likely in the AlarmKit calls, which are the newest API.
- **Not yet run on a device:** push delivery, AlarmKit behaviour, haptics and widgets can only be confirmed on your two iPhones.
- **Not yet run:** the TestFlight workflow, which needs your Apple account.

---

## Getting it onto both iPhones from Windows

You never need a Mac. GitHub's cloud Macs build and sign the app, and TestFlight installs it.

### 0. Put this in a private repository

Create a **private** GitHub repository and copy in the `OnlyUs` folder and the two files in `.github/workflows/`, keeping the same layout. Private repositories get 2,000 free Actions minutes a month. Mac minutes count ten times, so that is roughly 8 to 10 builds a month, which is plenty.

### 1. Apple Developer Program (US$99 a year)

Enrol at developer.apple.com/programs. This is unavoidable: push notifications, AlarmKit and TestFlight all need a paid membership. Approval usually takes a day or two.

Then, at developer.apple.com › Account:

1. **Membership details** – note your 10-character **Team ID**.
2. **Identifiers › +  › App IDs › App** – Bundle ID: the value of `APP_BUNDLE_ID` in `Config.xcconfig` (change it there first if you like; it must be unique). Tick **Push Notifications**, **Sign In with Apple**, **App Groups** and **Time Sensitive Notifications**.
3. **Keys › +** – name it "OnlyUs push", tick **Apple Push Notifications service (APNs)**, download the `.p8` file and note its **Key ID**. This one is for Firebase.

### 2. Firebase

At console.firebase.google.com:

1. **Add project** (Analytics off).
2. **Upgrade to the Blaze plan.** Cloud Functions and Storage require it. For two people usage stays inside the free allowances. Set a budget alert of US$1 in Google Cloud Billing so you would hear about anything unexpected.
3. **Add app › iOS**, with the same bundle ID. Download `GoogleService-Info.plist`.
4. **Authentication › Sign-in method › Apple › Enable.**
5. **Firestore Database › Create database** (production mode, a region near you).
6. **Storage › Get started.**
7. **Project settings › Cloud Messaging › APNs Authentication Key › Upload** the `.p8` from step 1.3, with its Key ID and your Team ID.

Deploy the backend from Windows (PowerShell, with Node.js 22 installed from nodejs.org):

```powershell
npm install -g firebase-tools
firebase login
cd OnlyUs\firebase
firebase use --add          # pick your project
cd functions; npm install; cd ..
firebase deploy
```

If the deploy asks to enable APIs or set a cleanup policy for build images, say yes.

### 3. App Store Connect

At appstoreconnect.apple.com:

1. **Apps › + › New App** – iOS, name "OnlyUs" (add a word if the name is taken; it is only shown in TestFlight), your bundle ID, any SKU.
2. **Users and Access › Integrations › App Store Connect API › +** – role **Admin**. Download the `.p8` and note the **Key ID** and **Issuer ID**. This key lets the cloud Mac sign and upload for you.

### 4. GitHub secrets

In your private repository: **Settings › Secrets and variables › Actions › New repository secret**. Add:

| Secret | Value |
| --- | --- |
| `APPLE_TEAM_ID` | Team ID from step 1.1 |
| `ASC_KEY_ID` | Key ID from step 3.2 |
| `ASC_ISSUER_ID` | Issuer ID from step 3.2 |
| `ASC_KEY_P8` | The whole text of the App Store Connect `.p8` file (open it in Notepad) |
| `GOOGLE_SERVICE_INFO_PLIST_BASE64` | Your `GoogleService-Info.plist`, base64-encoded |

To get the last one on Windows:

```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("GoogleService-Info.plist")) | Set-Clipboard
```

### 5. Build

**Actions › OnlyUs · build check › Run workflow** first. When it is green, run **OnlyUs · TestFlight**. About 15 minutes later the build appears in App Store Connect › TestFlight.

If signing fails mentioning the app group, create it by hand at developer.apple.com › Identifiers › App Groups with the ID `group.<your bundle ID>`, then run the workflow again.

### 6. Install

- **You:** install the TestFlight app on your iPhone and sign in with your Apple Account. The build is there under internal testing.
- **Her:** in App Store Connect › TestFlight, create an **external** group, add her email and add the build. The first external build gets a short Apple review, usually within a day. She then gets an email, installs TestFlight, and taps Install. She does not need a developer account.

TestFlight builds expire after 90 days. Run the TestFlight workflow again every couple of months and both phones update in place, keeping all data.

### 7. First launch, for the surprise

1. Open OnlyUs on your phone, sign in with Apple, enter your name, and tap **Create our invitation**.
2. Add your photo in **Us › Settings**, set the countdown, add a first memory and write tomorrow's note, so it is already yours when she arrives.
3. Send her the code. She signs in, enters it, and you tap **Accept**.
4. On both phones: allow notifications, then **Wake › Allow alarms**.
5. Add the widgets: long-press the Home Screen › Edit › Add Widget › OnlyUs. For the Lock Screen: long-press it › Customize.

### Other ways to build, if you prefer

- **Codemagic** (codemagic.io) – a hosted Mac build service with a free tier and a guided setup for signing. Point it at the same repository and use `xcodegen generate` as a pre-build step.
- **Rent a cloud Mac** (MacinCloud, about US$1 an hour) – if you want to open the project in Xcode and watch it run in the Simulator. Run `brew install xcodegen && xcodegen generate` in the `OnlyUs` folder, then open `OnlyUs.xcodeproj`.

## Ongoing cost

| Item | Cost |
| --- | --- |
| Apple Developer Program | US$99 a year |
| Firebase (Blaze) | Expected US$0 at this scale; a billing account is required |
| GitHub Actions | US$0 within the free minutes |

## Working on the backend

```bash
cd firebase/functions && npm install
cd ../tests && npm install && npm test   # needs Java 21+
```

Sounds are synthesised by `tools/make_sounds.py`, so there is no third-party audio. Edit the note sequences there and re-run it to change any sound.
