# Website and account portal copy

Edit English messages in [the catalog](catalog/source/en-US.ftl). Each message
has a sidecar in `catalog/meta/` with its context, arguments and review class.
Follow the compiler's `tools/i18n/README.md` when adding or retiring a message
or refreshing its source revision. Keep `legal` and `statutory` messages in
their source text until their translations are approved. Translate `consent`
and `payment` messages through the normal catalog workflow; their sidecars keep
`auto_merge: false`.

## The services Terms

`/terms` is shown in a language only when every `account.terms.*` message and the
line `account.portal.english.notice.withterms` are translated. Until then the page
is English there, and the portal's notice says so. `update.mjs --write` works this
out and writes the languages to `generated/terms-locales.mjs`. To add one, import
its approved rows and its notice line, then regenerate:

```sh
export I18N_COMPILER=/path/to/i18n-catalog
node i18n/import-terms.mjs <locale> <rows.jsonl> "<notice line>"
node i18n/update.mjs --write
```

`rows.jsonl` holds one JSON object per message: `id`, the source text as `en`
and the translation as `tr`. A row that stays as it is in the source has the
same text in both. The import refuses rows that don't cover the document or
don't match today's English. Don't edit `app-terms.ftl` by hand.

To change the English, edit the source, run `i18n-catalog lock i18n/catalog`,
copy each new `source` hash into its sidecar, import the full set of rows again,
with the notice line, for every language that has the Terms, and regenerate once
at the end. The build fails while any language is still on the old English.

## Withdrawal

The withdraw step covers the page, its messages and the confirmation email. It is
shown in a language only when that language has the Terms and every message of the
step. Until then the step is English there, and the portal's notice says so. To add
one, import its approved rows and regenerate:

```sh
export I18N_COMPILER=/path/to/i18n-catalog
node i18n/import-rows.mjs <locale> app-withdrawal.ftl <rows.jsonl>
node i18n/update.mjs --write
```

The rows cover `account.withdrawal.*`, except the checkout prompt
`tickstartmyservicenowcontinue`, and the portal messages listed in
[terms.mjs](terms.mjs). One of them is the shorter notice,
`account.portal.english.notice.withwithdrawal`. `update.mjs --write` names a
language that has that notice but not the whole step, and `make check` fails. That
also happens when you add a message to the step or change its English, so bring the
new translations in the same commit.

`account.withdrawal.terms` is the Terms paragraph that quotes the translated button.
Keep its English and its slots the same as the original paragraph,
`account.terms.n1youcanwithdrawwithin14daysforafullrefundwhere`. That one quotes the
English button and is still used wherever the step is in English.

## Other approved rows

Both imports refuse a message whose own Worker doesn't serve the language.
`import-rows.mjs` takes any set of approved messages, such as the lines where a
reader agrees to the Terms. Give each set its own file, named `app-<set>.ftl`. The
rows have the same form as the Terms rows. The import refuses a row that doesn't
match today's English, or a set that leaves out a message its file already has. A
message the language already has in another file stays there, and its row must match.

## The public site

For changes to the public site, edit layouts in [pages](pages/). A
`[[i18n:message.id]]` marker reads the corresponding message. Keep IDs, URLs
and code used by browsers as fixed values. When a sentence has an inline link
or command, keep it with the sentence and preserve its markup in protected
slots. The Dayground generator reads the catalog before expanding the worked
examples in `scripts/dayground/dayground.src.md`.

Both Workers serve `en-US`, `de`, `es-419`, `fr`, `hi`, `id`, `it`, `ja`, `ko`, `mr`, `my`, `pt-BR`, `te`, `th` and `zh-Hans`. The site also
serves `vi`; the account portal stays in English for Vietnamese, so `vi` is absent from the `account` bundle here and in the compiler's registry. The site generates English files in `public/` and all packaged locales in `dist/public/`,
and reads the `website` bundle for copy composed by the Worker. The account
portal reads the `account` bundle for pages and transactional mail.

Build `i18n-catalog` from the revision in [compiler.json](compiler.json). From
the repository root, regenerate the bundles and check the public site.

```sh
I18N_COMPILER=/path/to/i18n-catalog node i18n/update.mjs --write
make stamp
make check
```

Run `npm test` in `account/` for portal changes. Commit the catalog and
generated output together.

## The privacy policy

The policy lives on solpbc.org. Once `https://solpbc.org/<slug>/privacy` answers
in a language, add that locale to `PRIVACY_LOCALES` in [privacy.mjs](privacy.mjs).
Privacy links on pages in that language then point there, and the line saying the
policy is in English comes off. A language whose checkout is still in English
keeps a line that says so without naming the policy.

## Draft locales

Any future draft locale registered in the pinned locale registry (`tier: "draft"`; `development` released, `production` withheld) keeps its draft translations in `catalog/translations/<locale>.ftl` (or sharded files under `catalog/translations/<locale>/`), and production builds exclude it. The fifteen translated locales (`de`, `es-419`, `fr`, `hi`, `id`, `it`, `ja`, `ko`, `mr`, `my`, `pt-BR`, `te`, `th`, `vi` and `zh-Hans`) are released in production alongside `en-US`. Unapproved legal and statutory messages stay absent from translation files for draft and ordinary release locales and fall back to English in development and production builds. When editing English prose, run `i18n-catalog lock i18n/catalog` to refresh `source-lock.json`, copy each changed `source` hash into its sidecar `source_revision`, and do not pass `--acknowledge <locale>` for any locale whose translation you have not updated: leaving prior acknowledgments untouched marks edited entries stale until a translator updates them.

## Handle policy

Translate `account.handles.*` in the account catalog. Each entry holds one or
more complete labels. Follow the translator notes in `catalog/meta/`. The
production build combines all the portal's languages and requires a current
translation for each one. Have a fluent reader check the labels and ordinary
names that should still pass before opening registration.

When `node i18n/update.mjs --write` changes `account/policy/src/pds_labels.inc`,
rebuild the Worker module and copy the generated rules and test cases to a
writable journal checkout. Set `JOURNAL` to its root and run from this repository.

```sh
cargo build --locked --release --manifest-path account/policy/Cargo.toml --target wasm32-unknown-unknown
cp account/policy/target/wasm32-unknown-unknown/release/solstone_handle_policy.wasm account/policy/policy.wasm
cp account/policy/src/pds_labels.inc "$JOURNAL/core/crates/solstone-core-journal-cli/src/"
cp account/policy/cases.json "$JOURNAL/core/contracts/pds-handle-cases.json"
node i18n/update.mjs --check --journal "$JOURNAL"
```

Run the portal tests and the journal’s `classify_registration_names` test with
the `journal-pds` feature enabled. Commit both updates together.
