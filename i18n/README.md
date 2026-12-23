# Website and account portal copy

Edit English messages in [the catalog](catalog/source/en-US.ftl). Each message
has a sidecar in `catalog/meta/` with its context, arguments and review class.
Follow the compiler's `tools/i18n/README.md` when adding or retiring a message
or refreshing its source revision. Keep `legal` and `statutory` messages in
their source text until their translations are approved. Translate `consent`
and `payment` messages through the normal catalog workflow; their sidecars keep
`auto_merge: false`.

For changes to the public site, edit layouts in [pages](pages/). A
`[[i18n:message.id]]` marker reads the corresponding message. Keep IDs, URLs
and code used by browsers as fixed values. When a sentence has an inline link
or command, keep it with the sentence and preserve its markup in protected
slots. The Dayground generator reads the catalog before expanding the worked
examples in `scripts/dayground/dayground.src.md`.

Both Workers serve `en-US`, `de`, `es-419`, `fr`, `hi`, `it`, `my`, `pt-BR`, `te`, `th` and `zh-Hans`. The site generates English files in `public/` and all packaged locales in `dist/public/`,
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

Any future draft locale registered in the pinned locale registry (`tier: "draft"`; `development` released, `production` withheld) keeps its draft translations in `catalog/translations/<locale>.ftl` (or sharded files under `catalog/translations/<locale>/`), and production builds exclude it. The ten translated locales (`de`, `es-419`, `fr`, `hi`, `it`, `my`, `pt-BR`, `te`, `th` and `zh-Hans`) are released in production alongside `en-US`. Unapproved legal and statutory messages stay absent from translation files for draft and ordinary release locales and fall back to English in development and production builds. When editing English prose, run `i18n-catalog lock i18n/catalog` to refresh `source-lock.json`, copy each changed `source` hash into its sidecar `source_revision`, and do not pass `--acknowledge <locale>` for any locale whose translation you have not updated: leaving prior acknowledgments untouched marks edited entries stale until a translator updates them.
