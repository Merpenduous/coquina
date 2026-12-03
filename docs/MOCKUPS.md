# Mockup gallery (#/mockups)

A hidden page on the website where the owner and the reviewers he names look at screen mockups (pictures of planned
app screens) on their phones and leave feedback on each one until the screen is approved (locked). It replaces a
separate review app. It is not in the nav.

Open it at **https://coquina.classical.coffee/#/mockups** (one screen: `#/mockups/<screen-id>`, e.g.
`#/mockups/recipes-tab`).

## Who can use it

| Who | How they are recognized | What they can do |
| --- | --- | --- |
| Owner | The same verified sign-in address every other owner-only feature uses (`isAdmin` in `firebase/functions/lib/feedbackDigest.js`, `isTodd()` in the rules) | Everything: view, feedback, **Mark approved** / **Reopen**, add mockups |
| Reviewer | Their account's uid is in the server-only Firestore doc `ops/mockups` (`reviewerUids`) | View and leave feedback |
| Anyone else, signed in or not | | The page says **Not found** |

The check is on the server (the `mockupReview` callable, `firebase/functions/mockups.js`). The page's code is public,
like the rest of the site, but nothing can be read without the server's answer. The reviewer list is never in this repo.

### Adding or removing a reviewer (Todd runs this)

The person signs in to Coquina once (the app or the website) so their account exists. Then, from `firebase/`:

    npm --prefix functions ci                     # once
    node tools/mockups-reviewers.js list --project recipe-14bb2
    node tools/mockups-reviewers.js add <their sign-in email> --project recipe-14bb2                                  # dry run
    node tools/mockups-reviewers.js add <their sign-in email> --project recipe-14bb2 --write --confirm recipe-14bb2
    node tools/mockups-reviewers.js remove <their sign-in email> --project recipe-14bb2 --write --confirm recipe-14bb2

It takes effect on their next page load. Credentials: as every other admin tool (Application Default Credentials), e.g.

    powershell -NoProfile -File <path-to-repo>\firebase\tools\with-deployer.ps1 node tools/mockups-reviewers.js list --project recipe-14bb2

or `gcloud auth application-default login` as yourself (then `gcloud auth application-default set-quota-project recipe-14bb2`).

## Where things live (all server-only)

| What | Where |
| --- | --- |
| Pictures | Firebase Storage `mockups/<screen>/<version>.png` (or `.jpg` / `.webp`) |
| Versions | Firestore `ops/mockups/versions/<screen>--<version>`: screen, version, title, notes, uploaded when and by whom (first name) |
| Screens | Firestore `ops/mockups/screens/<screen>`: title, status `open` / `approved`, who changed it and when |
| Feedback | Firestore `ops/mockups/feedback/<auto id>`: version, uid, first name, verdict (`good` / `change`), comment, when |
| Reviewers | Firestore `ops/mockups` `reviewerUids` |

No rule in `firestore.rules` matches `ops/*` and `storage.rules` ends in a deny-all, so no client (not even the owner's)
can read or write any of it directly: only the Admin SDK can (the callable and the tools). **No rules change was needed.**
Pictures reach the page through the callable as base64 (as the family box photos do), so there are no signed URLs and
no IAM change. Cost: one more callable (free tier); pictures are at most 3 MB each.

Names: the first word of the signed-in account's display name (from the sign-in token, so nobody can type someone
else's), shown only on this page. No email is kept.

Why not the existing feedback pipeline? `feedback/*` only takes its exact app fields (a `kind` / `mockupId` would need a
rules change), every item would go through the nightly digest's model run (cost and noise), and reviewers could not
read each other's feedback or see an approved state without a new callable anyway.

## Adding mockups

### A folder at once (the usual way)

Put the pictures in a folder with a `mockups.json`:

```json
[
  { "screen": "Recipes tab", "version": "v2", "title": "Bigger cards", "notes": "Cards are taller; filter chips moved up.", "file": "recipes-tab-v2.png" },
  { "screen": "Plan quick add", "version": "v1", "title": "First try", "notes": "", "file": "plan-quick-add-v1.png" }
]
```

(`{ "mockups": [ ... ] }` works too.)

- `screen` groups versions on the page ("Recipes tab" -> id `recipes-tab`); at most 60 characters.
- `version` is the label shown ("v2"); the newest upload is shown first. The same screen + version again **replaces**
  that picture (its feedback stays).
- `title` and `notes` are optional (notes keep line breaks).
- `file` is a PNG, JPEG or WebP inside the folder, at most 3 MB. The type is read from the file's bytes.
- A new version of an **approved** screen reopens it for feedback.

Then, from `firebase/`:

    node tools/mockups-upload.js <folder> --project recipe-14bb2                                    # dry run: checks everything, uploads nothing
    node tools/mockups-upload.js <folder> --project recipe-14bb2 --write --confirm recipe-14bb2

Take one version down (its picture and entry; its feedback stays in Firestore, unlisted):

    node tools/mockups-upload.js --remove recipes-tab--v1 --project recipe-14bb2 --write --confirm recipe-14bb2

### One picture from the page

Signed in as the owner, the bottom of the page has **Add a mockup (owner)**: screen, version, title, notes and a
picture. Same rules as the manifest. Handy from a phone.

### When Claude makes the mockups

Claude has no Coquina credentials and must not upload to the live project. It makes the PNGs and a `mockups.json` in a
folder and hands the folder over (or Todd adds the pictures from the page). Todd runs the upload command above.

## Feedback and approval

Under each picture: **👍 Looks good** / **✏️ Needs changes** and a comment box (either a verdict or a comment is
enough). Everyone on the page sees who said what and when. Each screen has a status chip: **Open** or
**Approved (locked)**. The owner's **Mark approved** locks it (no more feedback; the callable refuses it too) and
**Reopen** opens it again.

Tap a picture for the full-screen view: pinch, double-tap, the mouse wheel or + / - to zoom, drag to pan, swipe or the
arrow keys for the other versions of that screen (left = older), Esc to close.

## Tests

- `firebase/functions/test/mockups.test.js`: the gate, uploads, list, images, feedback, approval (in-memory Firestore).
- `firebase/test/mockups.test.js`: the tools' guards and manifest checks, and end to end on the emulators: the tools
  upload the sample fixtures and add a reviewer, the callable answers the owner and the reviewer and says not-found to
  anyone else, and no client can read `ops/mockups/*` or Storage `mockups/*`.
- `firebase/test/fixtures/mockups/`: three generic **Sample** pictures and their manifest, for tests only. Never uploaded.
- `web/test/mockups.test.js`: Not found for refused callers, grouping and version order, sending and reading feedback,
  the viewer's zoom and swipe math.
