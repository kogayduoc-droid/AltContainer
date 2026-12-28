# Alt Container

**Alt Container** is an enhanced alternative edition of [LiveContainer](https://github.com/LiveContainer/LiveContainer) that lets you run unsigned iOS apps without installing them—now redesigned with a modern **iOS 18 Home Screen**, **interactive Widgets**, an **iPhone-style App Library**, **Landscape layout**, **In-App Notifications**, **Video / GIF Wallpapers**, and a **Side Multitask Drawer**.

---

## What's New in Alt Container

- **iOS 18 Home Screen & Landscape Mode**
  - Fixed paged app layout with strict fill-first pagination—no vertical scrolling and zero overlap. Every row holds **4 app cells** in both Portrait and Landscape; a page is completely filled before the next page starts. In Landscape a page holds roughly the first half of a Portrait page and the rest flows onto the next Landscape page. **Free placement**: in edit mode you can also drop an app onto any empty cell in the page (shown as faint dashed cells) to place it anywhere, leaving intentional gaps like iOS. Empty rows fill the rest of **every** page (not just the last), so apps can be dropped into the unused space below the content on any page. Arranging is direct finger-tracked dragging in edit mode: pick up any app or folder and drop it on any cell — occupied or empty — anywhere on the page (hold over another app briefly to stack it into a folder, iOS-style). Folders open with an iOS-style zoom over a blurred backdrop. **Apps and GIF/photo widgets share one free-placement layout**: apps, folders and widgets live in a single Home arrangement, so any app or widget can be dragged into any empty cell or empty row anywhere on a page — mixed together exactly where you drop them, with intentional gaps preserved across launches.
  - Full iPhone-style jiggle edit mode with drag-to-reorder apps, context menus, Accent Colors, and Spotlight Search. (Icon-shape styles — Light / Dark / Tinted icons and Large Icons — have been removed; app icons now always use their default artwork.)
  - Switch anytime between **iOS 18 Home Screen** and **Classic Tab Bar** via live visual previews in **Settings → Advanced**.
- **Interactive iOS 18 Widgets**
  - **Photo / GIF / Looping Short Video** widget
  - **Live Weather** widget (Open-Meteo, no API key required)
  - **App Status** widget (installed apps, active pop-ups, containers & certificate status)
  - **Live Clock & Date** widget (per-second digital time + analog clock face in Medium)
  - **Battery & Free Storage** widget
  - Adjustable **Widget Display Ratio** (`75% – 135%`) in both the Widget Gallery and Interface Settings.
  - **Move widgets anywhere**: in Home Screen edit mode, widgets use the same finger-tracked dragging as apps — pick one up and drop it onto another widget, an app cell, or any empty cell/row (or use its ↑ / ↓ buttons and context menu) to place it anywhere — including across pages and mixed between apps. Order also adjustable with ↑ / ↓ in the Widget Gallery and saved automatically. Long-pressing a photo/GIF widget opens the full widget menu (including **Pick Media**) — the media widget no longer hijacks long-presses with its own image-picker menu, so media widgets rearrange like every other widget.
- **Right Edge Bar (Multitask + Quick Actions) & iOS-Style Dock (Hotbar)**
  - Slim **vertical pill on the right edge** (like before, not in the corner; **swipe/flick left from it to expand — tapping it does not open it**; drag it up/down to reposition along the edge, long-press to reset its position; untouched for a moment it fades to a faint sliver but stays visible, touching it lights it back up); the full Multitask drawer is **vertical, along the right edge centred on the pill** (tap outside, the grip, or swipe right to collapse), with the classic translucent dark rounded bar. It has a compact app slider (all apps; tap to bring front/launch, double-tap a running app to close it) with Minimize/Restore and Close All controls, a **Settings gear**, and a segment toggle (or tapping the strip background) that switches to the quick-actions panel: **Install IPA**, **Bookmarks**, **Sources**, **Tweaks** and **Rotation Lock** (also toggleable in Settings → Advanced). Bookmark tray: long-press any app → **Bookmark App**; long-press a bookmarked icon to remove it. Toggle the quick-actions panel in Settings → Advanced. The looping video wallpaper pauses while a guest window is on screen, so guest apps keep their full frame rate. (The old Add IPA / Sources / Tweaks system tiles on the Home page were removed.)
  - Enlarged **bottom Dock sized like the iOS Dock, sitting flush at the very bottom of the screen**, holding up to **4 apps in one row** (portrait) / stacked on the left edge in landscape at full size. Open Settings from the gear button in the bottom-right dock drawer. Pinned apps move freely (long-press a Dock app → **Move Left/Right** or **Move Up/Down**), or pick/remove them via long-press → **Add to Dock / Remove from Dock** and in Settings → Advanced → Dock (Hotbar).
- **Home Folders — stack apps to create them**
  - In Home Screen edit mode, **drag one app and hold it over another app** to stack them into a folder (quick drag-and-drop still just reorders). Drop an app onto an existing folder to add it there.
  - Folders with at least 2 apps show as a single 2×2 folder tile (1 slot, like iOS); tap to expand, rename from the folder header or its context menu, and remove an app via long-press → **Remove from Folder**.
- **iPhone-Style App Library & Hidden Folder**
  - Swipe to the rightmost page for categorized 2×2 folders (*Recently Added*, *Games & JIT*, *Shared Apps*, *All Apps*) and a blurred **Hidden** folder protected by Face ID / Touch ID.
- **Side Multitask Drawer & Fullscreen Pop-ups**
  - Compact side pill **on the right edge** (small hitbox) that you **drag up/down to reposition** (long-press to reset); **flick left to expand** all installed & running apps with live status dots — tapping the pill does not open it, and left untouched it fades but remains visible. **Tap outside the expanded drawer to collapse it**.
  - Double-tap any running app icon (or double-tap the red button) to permanently close its pop-up; long-press for quick actions.
  - Maximizing a pop-up hides its top headbar completely, with a dedicated **Restore / Minimize** button in the side bar.
- **In-App iOS Notification Banners**
  - Slide-down frosted-glass notification banners with app icon, title, message, timestamp, stacking support, haptic feedback, tap actions, and swipe-up / X dismiss. Banners now float in their own window **above sheets** (try them in Settings → Advanced → Notifications), and also appear for real events such as a successful IPA install or creating a Home Folder. **Message notifications from your installed apps are captured too**: AltContainer registers as the `UNUserNotificationCenter` delegate, so when a guest app (e.g. chat) posts a local notification for a new message while running in AltContainer, the banner pops up here instead of being swallowed by iOS. Grant permission once in Settings → Advanced → Notifications → *Allow App Message Notifications*. (True APNs server push is bound to each app's original bundle ID and can't be delivered to a sideloaded copy, so this covers notifications the running guest app itself posts.)
- **Video / GIF / Photo Wallpapers & Alternate App Icons**
  - Pick looping videos, animated GIFs, or photos from Photos or Files.
  - Switch between **Red & Blue (Default)**, **Gold**, and **Glass** app icons inside **Settings → Advanced**.
- **Automatic System Language Localization**
  - Automatically adapts to your iOS system language (English & Vietnamese).

---

## Installation

Download the latest unsigned IPA from the [Releases](https://github.com/kogayduoc-droid/AltContainer/releases) page:

- `LiveContainer.ipa` — Standalone build (sign with SideStore, AltStore, Feather, ESign, etc.)
- `LiveContainer+SideStore.ipa` — Bundled with SideStore

Unsigned IPA builds are published as GitHub **pre-releases**: the automatic
`nightly` pre-release on every push to `main`, plus an on-demand dated
pre-release (`prerelease-YYYYMMDD-<commit>`) you can create from
**Actions → Xcode - Build → Run workflow** by enabling
“Create a GitHub pre-release with the unsigned IPAs” (works from any branch,
handy for testing a feature branch before merging). Sign the downloaded IPA
with SideStore / AltStore / Feather / ESign before installing.

All upstream LiveContainer features (JIT-less mode, multiple data containers, shared apps, tweaks, URL schemes, and Multitask windows) remain fully preserved.

---

## Credits

- Built on upstream **[LiveContainer/LiveContainer](https://github.com/LiveContainer/LiveContainer)** by [khanhduytran0](https://github.com/khanhduytran0), [Huge_Black](https://github.com/hugeBlack), and contributors.
- Maintained as an unofficial community edition at **[kogayduoc-droid/AltContainer](https://github.com/kogayduoc-droid/AltContainer)**.