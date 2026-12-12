# Changelog

All notable changes to **Redmine Subrocketchat** (`redmine_subrocketchat`, formerly `redmine_rocketchat`) are documented in this file.

## [2.0.2] - 2026-12-12

### Changed
- **Channels now mirror the Redmine project members exactly.** Redmine administrators are no longer treated as implicit chat members:
  - They are no longer auto-invited into a project's private Rocket.Chat group just by opening the project (login token, proxy login and `rooms.info` auto-invite).
  - The member reconciliation no longer keeps administrators that are not project members with a role granting `access_chat`; they are removed on the next reconciliation of the project.
  - The chat sidebar, the *Chat* project menu tab, the issue *Chat* link and all chat endpoints (session, proxy, issues, threads) are only available to chat members. While the plugin is not configured yet, administrators still see the chat UI with the setup hint.
  - Administrators who should take part in a project chat need a project membership with a chat role, like everybody else.
- The Rocket.Chat account used in EmbeddedChat must match the Redmine user (login or e-mail) before it is auto-invited; the previous bypass for administrators was removed.

### Upgrade notes
- Administrator accounts that were previously auto-invited stay in the channels until the next membership change of the respective project triggers a reconciliation.

## [2.0.1] - 2026-12-12

### Fixed
- **Model patches were never loaded on Redmine >= 5**: Redmine's `PluginLoader` executes `init.rb` inside Rails' `to_prepare` phase, so the nested `to_prepare` block in `init.rb` never ran in production. Member synchronization, channel creation/removal on module changes and issue threads silently did nothing. Patches are now applied directly on Redmine >= 5 (and via `to_prepare` on Redmine 4).
- **Incomplete member lists**: `groups.members` is now paginated; previously only the first 50 channel members were read, so larger channels were reconciled incorrectly.
- The API bot user (matched by its user id) and active Redmine admins are never removed from project channels.
- Logins are compared case-insensitively between Redmine and Rocket.Chat.
- Members of closed projects are kept; locked users are removed.

### Changed
- **Member synchronization reworked** into a debounced, project-wide reconciliation that is triggered by changes to project members, member roles (including group memberships and inherited roles), users (lock/unlock, login change), roles (`access_chat` permission) and the project module. Previously only direct changes to a member record were synchronized.

### Added
- Unit tests for the member synchronization with an in-memory fake Rocket.Chat API (`test/`), passing on Redmine 4, 5, 6 and 7.

### Upgrade notes
- After upgrading, existing channels are only reconciled on the next membership change of the respective project. Note that the reconciliation removes channel members that are not project members with the `access_chat` permission (e.g. users added manually in Rocket.Chat) and, unless `auto_create_users` is disabled, creates missing Rocket.Chat accounts.

## [2.0.0] - 2026-11-22

### Added
- **Renamed to `redmine_subrocketchat`** (`Subrocketchat`) as part of the [Subversive Tools](https://github.com/subversive-tools) plugin suite, with automatic seamless migration of existing `plugin_redmine_rocketchat` database settings.
- **Native `@embeddedchat/react` Integration**: Replaced the legacy `<iframe>` embedding with a native, DOM-integrated React chat component (`assets/javascripts/rocketchat_embedded.js`) that avoids third-party cookie blocks and `X-Frame-Options` restrictions.
- **Theme-Adaptive UI**: Dynamically inherits font family, font size, background, text, border, and primary accent colors from the active Redmine theme, with a compact single-row icon header matching the exact height of Redmine's `#top-menu`.
- **Draggable Resizable & Collapsible Sidebar**:
  - Smooth drag splitter on the left edge of the sidebar (`localStorage` persisted width, double-click to reset to `30em`).
  - Collapses into a right-aligned **Chat** tab in Redmine's `#main-menu` with a pulse/blink highlight indicator.
  - Responsive docking between the right sidebar (`> 1200px`) and the main content area (`<= 1200px`) using a single live chat instance without reconnecting.
- **Intra-Project PJAX Navigation**: Switching between project tabs (Overview, Issues, Kanban, Wiki, Gantt, Settings) swaps `#wrapper` via AJAX while keeping the Rocket.Chat sidebar open and connected without reloading.
- **`#1234` Issue Autocomplete Dropdown**: Typing `#` in the chat input opens a live searchable dropdown of visible project issues (`Enter` inserts a formatted Markdown issue link; `Shift+Enter` or clicking `💬 Thread` opens/starts the dedicated issue thread).
- **Per-Issue Chat Threads (`tmid`)**:
  - Added database migration `001_add_rocketchat_thread_id_to_issues.rb` (`issues.rocketchat_thread_id`).
  - Added a native **Chat** action link (`icon-comment` with active status dot) between *Edit* and *Watch* in the issue contextual bar.
  - Automatic switching directly into the issue's thread when creating a thread or opening an issue that already has an active thread.
  - Optional automatic creation of issue threads on issue creation and automatic posting of issue status changes/notes as thread replies.
- **Automatic User Provisioning & Token SSO**: Optionally creates missing Redmine users in Rocket.Chat (`/api/v1/users.create`) and supports resume token generation (`/api/v1/users.createToken` with optional `CREATE_TOKENS_FOR_USERS_SECRET`).
- **Built-in Rocket.Chat 8.x Compatibility Proxy**:
  - Eliminates browser CORS preflight issues by routing `/api/v1/*` requests through Redmine (`RocketChatController#proxy`).
  - Translates legacy `rooms.upload/:rid` calls to Rocket.Chat 8.x's two-step `rooms.media` + `rooms.mediaConfirm` upload workflow.
  - Translates deprecated `query={"tmid":...}` calls to `/api/v1/chat.getThreadMessages`.
  - Proxies authenticated `/file-upload/*` and `/ufs/*` media URLs and maps `channels.images` to `groups.files` so inline images, downloads, and the fullscreen `ImageGallery` lightbox work seamlessly in private project groups.

## [1.0.2] - 2024-12-03

### Added
- Initial release (`redmine_rocketchat`): automatic creation and deletion of private Rocket.Chat groups (`rm_<project_identifier>`), project member synchronization (`ProjectPatch`, `MemberPatch`), and iframe-based project tab / sidebar view.
