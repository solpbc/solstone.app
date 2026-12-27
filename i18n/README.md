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

Keep the original Terms paragraph that quotes the English button. Put the
version that quotes the translated button in `account.withdrawal.terms`.
Keep its English source and protected slots identical to the original.
Add the shorter notice as `account.portal.english.notice.withwithdrawal`
with the first approved translation.

The build counts the current translations in `account.withdrawal.*`, except
the checkout prompt `tickstartmyservicenowcontinue`. It also requires
the three portal messages listed in [terms.mjs](terms.mjs) and the shorter
notice. Regenerate and check `WITHDRAWAL_LOCALES` in
`generated/terms-locales.mjs`. A language needs the complete set and
the translated Terms. If a row is missing, the original paragraph and
notice still apply and withdrawal stays in English.

## The public site

For changes to the public site, edit layouts in [pages](pages/). A
`[[i18n:message.id]]` marker reads the corresponding message. Keep IDs, URLs
and code used by browsers as fixed values. When a sentence has an inline link
or command, keep it with the sentence and preserve its markup in protected
slots. The Dayground generator reads the catalog before expanding the worked
examples in `scripts/dayground/dayground.src.md`.

Both Workers serve `en-US`, `de`, `es-419`, `fr`, `hi`, `id`, `it`, `ja`, `ko`, `my`, `pt-BR`, `te`, `th` and `zh-Hans`. The site generates English files in `public/` and all packaged locales in `dist/public/`,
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

## Draft locales

Any future draft locale registered in the pinned locale registry (`tier: "draft"`; `development` released, `production` withheld) keeps its draft translations in `catalog/translations/<locale>.ftl` (or sharded files under `catalog/translations/<locale>/`), and production builds exclude it. The thirteen translated locales (`de`, `es-419`, `fr`, `hi`, `id`, `it`, `ja`, `ko`, `my`, `pt-BR`, `te`, `th` and `zh-Hans`) are released in production alongside `en-US`. Unapproved legal and statutory messages stay absent from translation files for draft and ordinary release locales and fall back to English in development and production builds. When editing English prose, run `i18n-catalog lock i18n/catalog` to refresh `source-lock.json`, copy each changed `source` hash into its sidecar `source_revision`, and do not pass `--acknowledge <locale>` for any locale whose translation you have not updated: leaving prior acknowledgments untouched marks edited entries stale until a translator updates them.

## Handle policy

Translate `account.handles.*` in the account catalog. Each entry holds one or
more complete labels. Follow the translator notes in `catalog/meta/`. The
production build combines all released languages and requires a current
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
