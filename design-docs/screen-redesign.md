# Stria interface redesign

The iPhone, iPad, and macOS designs share warm paper surfaces and ink-blue controls. The layout uses the space available on each device.

| Platform | Before | Runway reference | Implemented |
| --- | --- | --- | --- |
| iPhone | [Library](references/screen-redesign/before/iphone-library.png) · [Reader and agent](references/screen-redesign/before/iphone-agent.png) · [Settings](references/screen-redesign/before/iphone-settings.png) | [iPhone proposal](references/screen-redesign/runway/iphone.jpg) | [Library](references/screen-redesign/after/iphone-library.png) · [Reader and agent](references/screen-redesign/after/iphone-agent.png) · [Settings](references/screen-redesign/after/iphone-settings.png) |
| iPad | [Library](references/screen-redesign/before/ipad-library.png) · [Reader and agent](references/screen-redesign/before/ipad-agent.png) · [Settings](references/screen-redesign/before/ipad-settings.png) | [iPad proposal](references/screen-redesign/runway/ipad.jpg) | [Library](references/screen-redesign/after/ipad-library.png) · [Reader and agent](references/screen-redesign/after/ipad-agent.png) · [Settings](references/screen-redesign/after/ipad-settings.png) |
| macOS | [Library](references/screen-redesign/before/mac-library-cards.png) · [Reader and agent](references/screen-redesign/before/mac-reader.png) · [Settings](references/screen-redesign/before/mac-settings.png) | [Mac proposal](references/screen-redesign/runway/mac.jpg) | [Library](references/screen-redesign/after/mac-library-cards.png) · [Reader and agent](references/screen-redesign/after/mac-reader.png) · [Settings](references/screen-redesign/after/mac-settings.png) |

Each Runway proposal was generated through `runwayml-cli` using a contact sheet of captures from that platform. The live captures use sample PDFs on an iPhone 17 simulator, an 11-inch iPad Pro simulator, and an isolated Mac build.

- iPhone puts the first import action in the empty library and uses compact rows for imported PDFs. A Reading Tools menu groups Contents and OCR, leaving the Agent button visible. The page control supports previous, next, and direct navigation.
- iPad uses an adaptive cover grid, with a list in compact widths and at accessibility text sizes. The agent docks beside the PDF in portrait. Wider windows can also show Contents, which opens on thumbnails when the PDF has no outline.
- macOS retains the native toolbar and resizable panes. The side panes have width limits so the PDF keeps usable space. The agent composer sits below the transcript, and Settings has General, PDF Text, and Agent tabs.

Additional captures show the [iPhone agent in dark mode](references/screen-redesign/after/iphone-agent-dark.png) and the [compact Mac reader](references/screen-redesign/after/mac-reader-compact.png).

The generated references guided presentation. Stria uses its existing native navigation and real library metadata. The iPad inspector sits beside the PDF in portrait to keep both views visible while typing.
