# changelog

## [Unreleased]

### added

- solstone.app/features adds the people, places and projects your journal keeps notes on, and names more languages that can be transcribed on your journal's computer: Mandarin, Hindi, Thai, Telugu, Burmese, Indonesian, Korean and Japanese.
- solstone.app/features adds Mem notes, WhiteWind articles, and Facebook posts, comments and events to what you can bring in.
- solstone.app is now in Vietnamese. the services portal, the services terms and the privacy policy stay in English.
- solstone.app and the services portal are now in Marathi. the services terms and the withdraw and cancel steps are in Marathi too. checkout, renewal emails and the privacy policy stay in English.
- solstone.app and the services portal are now in Japanese and Korean, and solstone.app/features names them among solstone's languages.
- solstone.app/features now names Indonesian among solstone's languages.
- solstone.app and the services portal are now in Indonesian.
- solstone.app/gallery adds "the theatre, a walk," an interactive 3D playhouse built by Claude from William Shakespeare's 2025 demo journal. you walk it from backstage to the upper galleries, and a lens shows what's from his journal, from public history, or imagined.
- solstone.app/gallery adds two interactive pieces built by Claude from William Shakespeare's 2025 demo journal: "my 2025, stitched," a round cloth with a small picture for each day, and "good things from your 2025," a jar of folded notes you take out and open. the gallery shows the raw prompts for both, as run.
- you can buy confidential processing, encrypted backup or a solstone.me address from your journal without signing in first. to see your subscription or cancel, sign in at services.solstone.app with the email you paid with.
- solstone.app and the services portal are now in Brazilian Portuguese, and solstone.app/features names it among solstone's languages.
- solstone.app/features lists two more things that come into your journal, your Claude Code and Codex sessions and your Lunch Money transactions, and says email works with personal Outlook.com, Hotmail, Live and MSN accounts.
- solstone.app/integrate explains how to let an agent read transaction summaries or look up amounts.
- solstone.app/features adds Bluesky and Atmosphere posts, in-place Google Takeout photo imports, and solstone in your language, and updates the Photos library, folder, import, agent access, and private network entries to cover what the newest releases added.
- solstone.app/integrate adds ChatGPT setup steps to the agent connection table.
- solstone.app/integrate documents the pagination fields on list_activities pages (returned, days_returned, has_more and truncated) and removes the "next journal release" note from the Thunderbolt web instructions now that the journal supports it.
- solstone.app/gallery adds "living cells," an interactive mosaic built by Claude from William's 2025 demo journal, along with the raw prompt as run.
- solstone.app/gallery adds "the rest is arithmetic," an interactive flow built by Claude from William's year-end account, along with the raw prompt as run.
- solstone.app/integrate adds Thunderbolt setup steps, a JSON block to paste in, and notes on short connection names, Saved memories and when traffic passes through Thunderbolt's server.
- solstone.app/brand/stickers has every solstone sticker as a file ready for print, each with a note to paste into a print shop's order form, and the brand page links to it.
- the home page now shows six examples made by AI agents from William Shakespeare's public demo journal with links to open each one, three steps for how the journal works, and a checkable structure table linking to solstone.app/features and the source code.
- a "gallery" link joins the top bar and footer, opening solstone.app/gallery with examples made from William's demo journal and the raw prompts as run.
- solstone.app/features adds per-source switches and the agent request record, along with screenshots for those, the journal folder, and excluded apps and websites.
- solstone.app/features shows what makes solstone different, with screens from a public demo journal, and lists every capability with where it runs today. it links to pages on how what happened stays apart from what was inferred, on how your devices sync with your journal, and on how each device handles your screen, sound, pairing and the rest.
- each capability on solstone.app/features has its own link, the devices it works on link to where you get each app, and related capabilities and pages link to each other.
- a "features" link takes the place of "mobile" in the top bar. the page for phones and tablets is still at solstone.app/mobile, linked from the download page.
- solstone.app/features lists two more things that come into your journal, your email and the folders you choose, and Garmin as a body source.
- the watch capability on solstone.app/features covers the apple watch, android watch and Garmin watch apps, and says each is built to be lightweight.
- solstone.app/features lists three more things you can do: connect your iphone or ipad photo library, lock your dashboard, and share an experience with people you choose. the import, speaker, screenshot and agent capabilities cover what the newest releases added.

### changed

- the privacy links on solstone.app and in the services portal now open the privacy policy in the language you're reading, where there is a translation: German, Latin American Spanish, French, Hindi, Indonesian, Italian, Japanese, Korean, Burmese, Brazilian Portuguese, Telugu, Thai and Simplified Chinese. pages in those languages no longer say the policy is in English.
- the confidential processing page and the services terms describe speech transcription on the service more accurately.
- solstone.app now shows the solstone app icon as the logo on flat cream, and the transparent version has an open center. the downloads and the app icon sticker on solstone.app/brand, the icon on the mac download page, and the site's home screen icon all use it.
- solstone.app and the services portal read more naturally in Spanish, French, German and Italian. some lines in Telugu are corrected too.
- the encrypted backup page in the services portal now says it's the copy that is encrypted on your device. before, it said your journal was.

### fixed

- screens on solstone.app/features that had changed are retaken from journal 2.0.125: the week, the year, a day of Apple Health, the map, imports, Obsidian notes, a picture, a person, and export.
- solstone.app/features and its evidence page no longer say sources are kept verbatim or that your journal keeps the audio. they now say generated summaries are always separate and never rewrite what your journal keeps from your sources, and list what was said, who said it, the summary and your corrections as separate things.
- solstone.app/features/custody now shows how your device checks the fingerprint your journal sends back.
- solstone.app/features and its evidence page no longer say your journal guesses who spoke when no voice matches. they now say only saved voices match, context like a calendar invite can narrow which saved voices are checked, and unmatched lines stay unnamed.
- in German, headings on solstone.app keep their capital letters. before, some were all lowercase.
- the devices page under solstone.app/features said the key a device uses to reach your journal never leaves that device. on iphone, ipad and linux, the key can come along when you move to a new device. the page now says each device you pair gets its own key.
- signing in to the services portal now tells you when it couldn't email you a code, and why. before, it said "code sent" even when it hadn't sent one. "continue" also waits for the check that you're a person, and "request a new code" takes you back to the sign-in form.
- translated pages on solstone.app and the services portal now say their prices are in US dollars, written US$48 (US$ 48 in Brazilian Portuguese), because a bare $ can read as pesos or reais. English prices are unchanged. the Burmese and Telugu versions of solstone.app/integrate also no longer show "/yr" untranslated.
- the services portal's Brazilian Portuguese pages now use a decimal comma in prices with cents, such as US$ 4,99. the Italian install page now writes US$9.99, matching the other Italian prices.
- the same-computer capability on solstone.app/features now says you check your journal's mark before the app pairs, and agent access lists transactions.
- solstone.app/integrate links to the verified solstone listing in Claude's connector directory alongside the custom-connector option. both solstone.app/integrate and solstone.app/install put entering the pairing code before choosing what an agent may see. solstone.app/install and llms.txt name the own-domain route instead of a tunnel, and llms.txt adds the Claude directory listing, the ChatGPT plugin and Thunderbolt.
- solstone.app/features lists ChatGPT, Thunderbolt and Grok Build under agents, and Edge beside Chrome, Firefox and Safari for the solstone extension.
- eleven screens on solstone.app/features are retaken from the newest releases of the journal and the solstone extension: a person view, thinking, network, agent access, the journal's mark, the agent request record, the map, the year view, the import view, the day summary, and sites left out in the solstone extension.
- the install page, the mac download page, and the windows journal download page no longer say your journal opens in your browser at the end of setup, or call its first page "home".
- the watch capability on solstone.app/features no longer says Garmin works only with android phones, and the dashboard lock capability now includes iphone and ipad.
- three screens on solstone.app/features are retaken from the newest releases: the import page, the day summary and the source switches in the solstone app for windows.
- with JavaScript off, the brand page no longer shows copy buttons that do nothing.
- on the brand page, the one-color logo and the app icon squircle now look the same as their downloads, and copying their SVG gives you the same file.
- refreshed screenshots on solstone.app/features to show the newest journal release.
- eleven screens on solstone.app/features are retaken from the newest journal release.
- solstone.app/features lists the kinds of material you can let an agent read, the Telegram, Slack, Fireflies and Whisper files you can import, and, on its devices page, how a linux install gets updates.
- the devices page under solstone.app/features says android notifications arrive through your phone's push service.
- the evidence and custody pages under solstone.app/features no longer offer a link to an architecture page that doesn't exist.
- the page for the solstone app on phones and tablets is now at solstone.app/mobile. the old /phone address still works.
- the phone page says the solstone app for apple watch comes with the iphone app and needs watchos 26 or later.
- on the home page, arrows beside each part of "how your journal works" move to the previous or next part, and each device under "what goes in" links to its download page.
- section labels, the introduction under a page title, links to the next step and small print look the same on every page, in the text styles the brand system names.
- the install page and llms.txt say how to open your journal's agents app on each computer, instead of giving its address.
- the mac download page shows the journal app's current icon.
- the install page says the linux and windows apps find a journal on the same computer, and that one press connects.
- on a wide window, download pages with a single column of text use a panel that fits the text.
- the home page and install page call the journal's briefing the daily briefing, as the journal does.
- the install page no longer says to set up the journal first. it says you can start with your journal or with the solstone app and connect the two later.
- on the phone page, "get started" opens the steps to start a journal.
- mac setup instructions follow the numbered sequence across both apps, with source choices before the journal opens in your browser.
- windows setup instructions follow the steps in the solstone app, with sources off until you turn them on.
- windows setup instructions say where to open your journal: the journal app in the Start menu.
- the install page says what setup does when your computer can't run local thinking.
- the install page says setup starts with local thinking and its download size when your computer can run it, and that you can change it or decide later.
- the install page now points coding agents to their setup guide, and the guides agree on the first step for windows. linux instructions explain when the coding-agent skill is added and avoid running setup twice.
- on the download pages, file sizes now use your language's decimal mark, such as "1,2 GB" in German.
