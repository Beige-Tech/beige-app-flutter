# Chat update plan: bring the CP app chat changes to beigeApp

29 December 2026 · Beige user/client app · **All phases are code-complete and reviewed. Automated tests pass; device QA and the backend questions are open.**

Source: uncommitted work on `biegeCPapp`, branch `feature-chat-changes`, and its plan `docs/feature/SHOOT_CHAT_IMPLEMENTATION_PLAN.md`. Target: `biegeapp`, branch `feature-chat-changes`. Code paths below are relative to `lib/features/messages/` unless they start with `lib/`.

## Summary

The CP app rebuilt its chat around shoots that have two rooms, Client Chat and CP Chat, switched by two pills inside the thread. The user app has no such pair, so each row opens one chat. It gets the same thread design, inbox toggle and logic fixes, without the pills or anything that exists only to support them.

## Decisions

| Topic | Decision | Source |
|---|---|---|
| Client Chat / CP Chat pills in the thread | Not included | User |
| `Chats` / `Archived chats` toggle on the inbox | Included, same as CP | User |
| Depth | UI and logic fixes, not only a restyle | User |
| CP Chat room returned to a user account | Hidden from the inbox, never opened | User |
| Shoot room with no chat type (older rooms) | Shown as a normal chat, so existing chats do not disappear | Proposed |
| Shoot room of any other type, e.g. internal | Hidden, like CP Chat | Proposed |
| `To Client Chat` label above the composer | Not included; there is only one audience | Follows from no pills |
| Push notifications | Out of scope; stays on the `notifications` branch | Same as CP |
| Attachments, audio, emoji button, @mention highlight | Out of scope | Same as CP |

## What changed in the CP app, and what the user app takes

| CP change | User app |
|---|---|
| Two pills, in-place room switching, per-room panes | Skip |
| One inbox row per shoot, summed unread, `Client ·` / `CP ·` prefix | Skip; one row per chat |
| `Chats` / `Archived chats` toggle | Take |
| Inbox paging, 20 rooms per page (user app loads only the first 50) | Take |
| Unread count fixes | Take |
| New bubble, header, composer, reply strip and date design | Take |
| Tap a message to reply | Take, alongside the existing swipe and long press |
| Older messages load on scroll up (user app shows only the latest 30) | Take |
| Draft and reply target kept after leaving the chat | Take |
| View-only notice in archived and read-only chats | Take |
| Separate states for no access, chat removed and network error with Retry | Take |
| Sends and reactions never auto-retry | Take |
| Socket ticket per join, one joined room, catch-up after reconnect | Take |
| Room title cleanup, `Smeet #6008 - Client Chat` to `Smeet #6008` | Take |
| Profile lookup for the chat user ID | Skip; user app login already stores `userData.id`. Confirm in QA |

## Problems in the user app today

Found by reading the user app code. The CP app reproduced the unread problems in its own, near-identical code; they have not been reproduced here yet.

| Problem | Where | Fixed in |
|---|---|---|
| A live message can count twice: once on arrival, again on the refresh that follows | `conversation_list_providers.dart:197` and `:312` | Phase 2 |
| Searching drops the counts of chats missing from the results | `conversation_list_providers.dart:321` | Phase 2 |
| Relaunching can add 1 to chats that already have unread messages | `conversation_list_providers.dart:312` | Phase 2 |
| Every refresh fetches the latest message of every chat again | `conversation_list_providers.dart:327` | Phase 2 |
| A send that times out is retried up to 3 times and can post duplicates | `messages_remote_source.dart:124`, `retry_interceptor.dart` | Phase 1 |
| A chat can be marked read while the app is in the background or another screen covers it | `chat_thread_providers.dart:538` | Phase 4 |
| A removed member's messages can appear as the user's own | `chat_thread_providers.dart:69` | Phase 4 |
| Messages missed while disconnected do not appear in the open thread | `chat_thread_providers.dart:184` | Phase 5 |
| Shoot rooms are joined without a ticket | `messages_socket_source.dart:134` | Phase 5 |

## Layout

Existing Beige colours, text styles and spacing set the styling.

### Inbox

```text
┌────────────────────────────────────┐
│ ☰  Message                         │  unchanged toolbar
│ [    Chats     |  Archived chats ] │  NEW toggle, gold = selected
│ [ 🔍 Search conversation...      ] │
│                                    │
│ (S) Smeet #6008      5 / 05:25 PM  │
│     Admin reacted to your…     (3) │  no "Client ·" prefix
│ ────────────────────────────────── │
│ (P) Pranav #5818     4 / 03 Dec    │
│     You: Thanks, see you there     │
│              ◌ loading more        │  NEW paging
└────────────────────────────────────┘
```

- The toggle copies the look of `MeetingsTabBar`, which the app already uses.
- Archived empty state: "No archived chats".
- If no chats exist at all, the toggle stays visible so archived chats remain reachable; only search hides.

### Thread

```text
┌────────────────────────────────────┐
│ ‹  (👥) Smeet #6008             🔍 │  flat header, thin bottom line
│         5 participants             │  or "typing..."
├────────────────────────────────────┤  no pills here
│               Today                │  plain text date
│     ( Admin added Priya )          │  notice in a bordered pill
│                                    │
│    ╭──────────────────────╮        │
│    │ PRIYA (Sales Rep)    │        │  name and role inside bubble
│    │ Call time is 9 AM.   │        │
│ (P)╰             5:20 PM  ╯        │  small avatar at the bottom
│                                    │
│        ╭───────────────────────╮   │
│        │ ▎PRIYA                │   │  quoted reply
│        │ ▎Call time is 9 AM.   │   │
│        │ Great, thanks!        │   │
│        ╰            5:25 PM ✓✓ ╯   │  time and status inside, gold
├────────────────────────────────────┤
│ ▎Replying to Priya · Call time…  ✕ │  one line, only when replying
│ ( Write a message...           ↑ ) │  arrow send button
└────────────────────────────────────┘
```

### View-only thread

```text
│         Message history            │
├────────────────────────────────────┤
│ This chat is archived. You can     │  replaces composer; no reply
│ read messages but not reply.       │  or reaction actions
└────────────────────────────────────┘
```

### Visual changes at a glance

| Element | Now | After |
|---|---|---|
| Header | Grey panel, rounded bottom corners | Flat, page background, thin divider |
| Sender name and role | Above the bubble, first message of a group only | Inside every received bubble; name in gold capitals, role in a small pill |
| Avatar | 40dp, two initials, top | 28dp, one initial, bottom |
| Bubble shape | 16dp corners, square top corner | 18dp corners, tight bottom corner on the sender's side |
| Time and ticks | Under the bubble | Inside the bubble, bottom right |
| Date | Grey pill | Plain text |
| System notice | Plain text | Italic text in a bordered pill |
| Composer | Dark field, paper-plane icon | Lighter field, up-arrow icon, grows to 5 lines |
| Reply strip | Boxed, two lines | One line with a gold bar |

## Phases

| Phase | Goal | Files Touched | Done Criteria | Status |
|---|---|---|---|---|
| 1 | Room data and APIs: booking ID, chat type, status; `page`, `status` and ticket requests; no auto-retry on sends | `lib/core/network/api_endpoints.dart`; `data/dto/conversation_dto.dart`, `chat_details_dto.dart`, `pagination_envelope.dart`, new `shoot_chat_dto.dart`; `domain/entities/conversation.dart`, `chat_details.dart`, new `shoot_chat.dart`, `conversation_page.dart`, `socket_ticket.dart`; `messages_remote_source.dart`; repository contract and impl | IDs parse as text or number. Rooms without shoot data stay direct chats. Sends carry `skipRetry`. Mapping and request tests pass | Completed |
| 2 | Inbox: toggle, paging, unread fixes, hidden CP rooms, clean titles | `conversation_list_providers.dart`, `data/local/unread_store.dart`, `messages_screen.dart`, new `widgets/chat_filter_bar.dart` and `widgets/load_more_row.dart`, `lib/shared/util/conversation_title.dart` | One live message adds exactly 1. Search and Archived never change counts. CP rooms never appear or count. Existing inbox tests pass | Completed |
| 3 | Thread restyle to the layout above | `message_bubble.dart`, `audio_bubble.dart`, new `message_sender.dart`, `chat_app_bar.dart`, `chat_composer.dart`, `day_separator.dart`, `reply_composer_strip.dart`, `chat_thread_screen.dart`, new `chat_thread_body.dart`, `chat_view_only_notice.dart`, `scroll_anchor.dart` | Matches the layout. Fits 320dp width and 200% text. Search and iOS edge swipe tests pass | Completed |
| 4 | Thread behaviour: older messages, tap to reply, kept drafts, view-only, access errors, correct read receipts | `chat_thread_providers.dart`, `active_chat_room_provider.dart`, `chat_thread_screen.dart`, new `chat_drafts_provider.dart`, `domain/entities/message.dart` (which messages can be replied to) | Older pages load without a jump. Only the visible foreground chat is marked read. Archived chats cannot send. Retry works after a failed load | Completed |
| 5 | Live chat: tickets, one joined room, retry, reconnect catch-up | `messages_socket_source.dart`, `messages_repository_provider.dart`, `domain/events/chat_socket_event.dart`, `chat_thread_providers.dart` | Shoot rooms join with a new ticket each time, direct chats without one. Missed messages appear once. Tickets and message text never reach the logs | Completed |
| 6 | Verify | `test/features/messages/`, this document | `flutter analyze` adds no issues, all message tests pass, QA table below run on iOS and Android | In Progress: device QA left |

Each phase ends in a working app and can be reviewed alone. Phases 1 and 2 ship together, because the repository's list method changes shape.

## Implementation notes

- **Simpler than CP.** There is one room per screen, so `ChatThreadNotifier` keeps owning the join. No `shoot_chat_providers.dart`, `chat_room_pane.dart`, `chat_room_tabs.dart` or `inbox_entry.dart`.
- **Opening a chat.** If the inbox already knows the room, join at once. Otherwise read room details first to learn its type and status, as a notification tap will need. A CP room shows "Chat unavailable". If the lookup fails, show Retry and no composer.
- **Routes stay as they are.** `ChatArgs` and `lib/app/router.dart` do not change, which avoids a conflict with the `notifications` branch, where the chat route was edited.
- **Hidden rooms.** Filter in the inbox notifier, not only in the widget, so previews, counts and live events skip them too. If a whole page is hidden, load the next one.
- **Archived while open.** History stays readable and the composer becomes the notice.
- **Access errors.** 403 closes the chat and removes it from the inbox. 404 shows "Chat unavailable". Anything else offers Retry. None of these log the user out.
- **Joining.** Up to 3 attempts with a new ticket each time, then a message that live updates are unavailable. History and sending still work.
- **Message list.** Reversed list with the newest message at the bottom, so older pages do not move the view. This replaces the scroll-to-end code.
- **App differences to respect.** Keep `TopMessage` (CP uses `SnackBar`), the inbox skeleton loader, `actionLabel`/`onAction` on `AppEmptyState`, and `lib/shared/util/role_label.dart`. CP text styles such as `body11` and `body15` do not exist here; use the nearest existing style instead of adding tokens.
- **Tests.** Port the relevant CP tests and drop the pill, grouping and switching cases. Baseline on 29 December 2026: all 13 existing message tests pass.

### Decisions made while building

- **A refused ticket does not close the chat by itself.** On 403 or 404 the app checks room details. If the user still has access, the chat stays open and only live updates stop.
- **Failed messages return to the draft** when the user leaves the chat, unless they have typed something else.
- **Differences from CP.** The app also keeps the view in place when a message arrives while scrolled up, keeps a reopened chat marked as visible, and counts unread correctly when a live message arrives before the list has loaded. The CP app may need the same fixes.

## Risks

| Risk | Handling |
|---|---|
| CP code is uncommitted and its device checks are unfinished, so it may still change | Compare again with CP before each phase; ideally commit the CP work first |
| Hiding rooms by type could hide a chat a user needs | Hide only when the backend names a non-client type; check with a real client account |
| Ticket endpoint may reject client accounts | Ask the backend (question 1). Chats stay usable without live updates |
| Rollback | One commit per phase, so any phase can be reverted. No stored data format changes |

## Open questions for backend

| # | Question | Blocks | Until answered |
|---|---|---|---|
| 1 | Do client accounts get tickets from `POST external-chat/room/:roomId/socket-ticket`, and are joins without one rejected? | Phase 5 sign-off | Build as in CP and test on dev |
| 2 | Can `GET external-chat/rooms` return `cp` or internal rooms to a client account? The app hides them, but the server should not send them | Nothing | Hide in the app |
| 3 | Is `status=active` / `status=archived` supported for client accounts? | Toggle sign-off | Build as in CP and test on dev |
| 4 | Is `userData.id` from login the ID that `joinRoom` expects? | Phase 5 sign-off | Use it, as today |

## QA: Manual Test Summary

Run on one iPhone and one Android phone with a dev client account. You need a second account (CP or admin web) to send messages, one archived chat, and one chat with more than 30 messages. Fill in Pass or Fail per platform.

| # | Area | Step | Expected Result | Edge Cases | iOS | Android |
|---|---|---|---|---|---|---|
| 1 | Inbox | Open Messages | Chats listed newest first, one row per chat, clean titles | No chats at all; offline | | |
| 2 | Inbox | Tap `Archived chats`, then `Chats` | Each list shows only its own chats | No archived chats; tap quickly back and forth | | |
| 3 | Inbox | Use an account whose shoot also has a CP Chat | Only the client chat is listed; CP messages add no badge | Search for the CP chat's name | | |
| 4 | Inbox | Scroll to the end with more than 20 chats | More chats load, no duplicates | Network lost while loading: Retry shows | | |
| 5 | Unread | Receive one message in a closed chat | Badge rises by exactly 1 | Pull to refresh right after; several messages quickly | | |
| 6 | Unread | Search, then clear the search | Badges unchanged | Search with no results | | |
| 7 | Unread | Close and reopen the app with unread chats | Badges unchanged | Messages arrived while closed | | |
| 8 | Unread | Open an unread chat, go back | Badge clears for that chat only | | | |
| 9 | Thread | Open a chat | New design, no Client/CP pills, no `To …` label, newest message visible | Very short chat; long name | | |
| 10 | Thread | Compare your own and received messages | Yours gold on the right; others grey on the left with name and role | Member removed from the chat; deleted and edited messages | | |
| 11 | Thread | Scroll up in a long chat | Older messages load without a jump | New message arrives while scrolled up | | |
| 12 | Thread | Search inside the chat, then close search | Matches only, then the full chat | No matches | | |
| 13 | Send | Send a message | Appears at once, ticks update, one copy only | Multi-line text; emoji; double tap on send | | |
| 14 | Send | Send on a very slow or dropped network | Marked not sent, or sent once; never duplicated | Check the other account for duplicates | | |
| 15 | Reply | Tap a message, then send | Reply strip shows, keyboard opens, quote appears in the bubble | Swipe to reply; long press then Reply; cancel with ✕ | | |
| 16 | Reply | Type a draft and pick a reply, leave, reopen | Both are still there | Log out and in: both gone | | |
| 17 | Reactions | Long press and add an emoji | Reaction shows on both accounts | Offline: reaction is removed with an error | | |
| 18 | Live | Other account types, sends, edits, deletes | `typing...` shows, all changes appear live | | | |
| 19 | Live | Turn on airplane mode, receive messages, turn it off | Missed messages appear once | Offline longer than 10 minutes | | |
| 20 | Live | Put the app in the background with a chat open, receive a message | Not marked read until you return | Chat details open on top | | |
| 21 | View-only | Open an archived chat | History visible, notice replaces composer, no reply or reaction | Read-only chat | | |
| 22 | View-only | Archive a chat while it is open | Composer turns into the notice; chat moves to Archived | Reactivated while open | | |
| 23 | Access | Remove the user from an open chat | "Chat unavailable", chat leaves the inbox, user stays logged in | Removed while the app is closed | | |
| 24 | Errors | Open a chat offline, reconnect, tap Retry | Messages load | | | |
| 25 | Details | Tap the chat header | Correct participants; back returns to the same chat | | | |
| 26 | Navigation | Go back from a chat | Inbox at the same position, keyboard closed | iOS edge swipe; Android back gesture | | |
| 27 | Layout | Small phone and largest text size, keyboard open | Nothing clipped; composer and last message visible | Five-line draft with a reply strip | | |
| 28 | Accessibility | Use VoiceOver and TalkBack | Toggle announces its selected state; messages read sender, text and time | | | |
| 29 | Session | Log out, log in as another user | No chats, drafts or badges from the first user | | | |
| 30 | Regression | Open Meetings, My Shoots, File Manager | Unchanged | Create a meeting and pick participants | | |

## Later: push notifications

The `notifications` branch opens a chat with only its room ID. Phase 4 supports that. After the branches merge, test notification taps with the app open, in the background and closed.
