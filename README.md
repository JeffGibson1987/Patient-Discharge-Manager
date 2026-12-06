# Case Log

An iPhone case log for cardiac surgery. It records each operation with the patient's
PHI, post-op events and discharge, and makes a weekly discharge list as an Excel workbook
(or a PDF for printing) that you share into your corporate Outlook.

This is **Phase 1**: everything stays on one iPhone. Phase 2 (sending the email from the
app via Microsoft Graph) and Phase 3 (Azure backup and sync) come later.

## Build and run

You need a Mac with Xcode 15 or later, and an iPhone on iOS 17 or later.

1. Install XcodeGen, which creates the Xcode project from `project.yml`:
   ```sh
   brew install xcodegen
   ```
2. In this folder, generate and open the project:
   ```sh
   xcodegen generate
   open CaseLog.xcodeproj
   ```
3. In Xcode, select the **CaseLog** target, open **Signing & Capabilities**, and pick your
   team. If the bundle id `com.jeffgibson.caselog` is taken, change it there.
4. Plug in your iPhone, select it as the run destination, and press **Run** (⌘R).
   The first time, iOS asks you to trust the developer under
   Settings > General > VPN & Device Management.
5. To run the tests, press ⌘U with an iOS simulator selected.

Run `xcodegen generate` again whenever files are added or `project.yml` changes.
The generated `CaseLog.xcodeproj` is not committed.

## What Phase 1 does

- **Cases:** first and last name, DOB, gender, surgery date (age is calculated),
  surgeon, referring provider, procedures.
- **Post-op events:** the STS-style categories and subcategories from the
  Tristar discharge spreadsheet, each with a date and a note.
- **Discharge:** date, destination (Home, SNF, Rehab, Other) and notes.
- **Weekly discharge list:** pick a Monday-to-Sunday week, check the list, tap
  **Share Excel**, and choose Outlook. The workbook has two tabs:
  - **Discharge list:** one readable row per patient for the office, with a title and summary,
    complications in red, SNF and Rehab discharges in amber, filters, a frozen header, and
    two columns for the office to fill in (Follow-up booked, with a Yes / No / Pending
    dropdown, and Office notes). It prints landscape, one page wide.
  - **Tristar format:** the 42 columns of the Discharge List sheet in the Tristar spreadsheet,
    so rows can be copied and pasted into it. Notes 1 holds the discharge notes and the
    following Notes columns hold each complication's note.

  **Share PDF for printing** makes a read-only PDF of the same list.

## HIPAA safeguards in this build

| Safeguard | How |
| --- | --- |
| Encryption at rest | Data Protection *Complete* on the database and the exported PDF; the app refuses to show PHI if the iPhone has no passcode |
| No cloud copies | The store is excluded from iCloud and computer backups, and CloudKit is off |
| Access control | Face ID / Touch ID / passcode on launch, and again after 2 minutes in the background (adjustable in Settings) |
| Screen privacy | A cover hides PHI in the app switcher |
| Audit log | Unlocks, views, creates, edits, deletes, restores and exports are logged on the device (Settings > Audit log). The log holds no PHI |
| Integrity | Deleted cases go to Recently Deleted for 30 days before they're purged |
| Export | The Excel and PDF file names and metadata hold no PHI, and the workbook has no macros; AirDrop, Messages, Apple Mail, Print, Copy and Save to Photos are removed from the share sheet; the file is deleted as soon as sharing ends |
| Third parties | No analytics, crash reporting or other SDKs |

Not yet done, and planned before wider use: blocking copy and paste of PHI, wiping after
repeated failed unlocks, and a written risk assessment. Deleting the app deletes all its
cases, since nothing is backed up until Phase 3.
