# Build 355 – managed panel notifications

The normal `notify.mobile_app_…` message (without a panel command) stays unchanged.
The following new payloads use the same local push channel. No HA entity IDs,
appliance rules, new listeners, or credentials are compiled into the app.

Example (replace the service with your own registered test iPad):

```yaml
action: notify.mobile_app_ipad_example
data:
  message: command_panel_show
  data:
    id: boiler-example-unique-occurrence
    title: Ошибка котла
    message: Проверьте котёл
    severity: important
    style: fullscreen
    dismiss: manual
    wake: true
    sound: once
    ack_event: true
```

A different HA automation can send a dishwasher notification with
`style: banner`, `severity: normal`, `dismiss: ha`, `sound: once`, and
any desired `wake`. Detecting the opened door remains entirely in HA:

```yaml
action: notify.mobile_app_ipad_example
data:
  message: command_panel_dismiss
  data:
    id: dishwasher-example-unique-occurrence
```

| Field | Values |
| --- | --- |
| id | Required, unique ID **per occurrence**, max 128 characters. Reuse this ID for updates or removal, not for future occurrences. |
| message | Required body, max 2048 characters. |
| title | Optional, max 180 characters. |
| severity | normal, important, critical. Default normal. |
| style | banner, fullscreen, history. Default banner for normal, fullscreen otherwise. History is silent. |
| dismiss | timeout, manual, ha, either. Default timeout for normal, manual otherwise. Explicit HA dismissal always works. manual/either provide acknowledgement; ha has no confirmation button. |
| seconds | Timeout in seconds (3–86400, default 10). Runs from receipt even while queued. |
| sound | silent, once, repeat. Default once; critical repeats. Normal always uses standard iOS sound and repeat is treated as once. |
| repeat_seconds | 5–600 seconds, default 20. Does not overlap longer audio. |
| tone | preferred, chime, alarm, custom_warning, custom_critical. Only important/critical use these. |
| wake | Boolean, default false for normal and true otherwise. Holds configured active brightness while displayed when kiosk display controller is running. |
| ack_event | Boolean, default false. Explicit confirmation emits HA event, not an appliance action. |

`command_panel_update` accepts the same complete payload and replaces the
fields for the same ID; `command_panel_dismiss` accepts only id;
`command_panel_clear` removes all active managed notifications, not the
local history. `command_panel_sync` accepts `data.items` (array of complete
payloads, up to 32) and reconciles the active set atomically after validation.
Acknowledged, expired or history-only occurrence IDs are suppressed on
resends while present in the bounded history (64 records). Priority is
critical > important > normal, and ties use arrival order. Only the leading
notification is displayed/audible; others wait. Mute silences the selected
occurrence without dismissing it. Queue and history are bounded; in an
overflow a lower-priority incoming notification cannot displace a critical
one.

On successful local push subscription the panel requests reconciliation
via HA event `ha_dashboard_notification_sync_requested`. Configure a HA
automation to resend the authoritative snapshot with `command_panel_sync`.
The panel retains active notifications and pending acknowledgements locally
across a disconnect and app restart for the same HA registration. Logout
or disabling the integration clears managed state. No secret is added to
the saved state. Do not include passwords or sensitive data in alert text.

The existing local mobile_app webhook sends
`ha_dashboard_notification_ack` with `id`, `event_id` (unique receipt ID
for deduplication) and `panel` (device name). The receiving HA automation
should handle retries idempotently and remove the occurrence from its
authoritative state. Acknowledgement is not confirmation of repair.
If offline the panel stores pending ACKs and retries when connected.
These events are restricted to the existing local webhook; no new
Internet path is opened.

Settings > Notifications allows independent important/critical default
sounds, relative volume, audition, and importing MP3/WAV/M4A (≤10 MB,
≤60 seconds) from device files. Audio cannot be downloaded by a notification.
The ordinary iOS sound remains subject to iOS system volume/notifications.

This panel is a supplementary notification display. It requires the app
to remain running in the foreground with network connectivity for timely
new alerts, and cannot guarantee waking a locked or powered-off iPad.
Do not use it as the sole alarm for a safety-critical condition.

Physical iOS 12.5.8 acceptance: install over 354, confirm credentials,
language and schedule survive app relaunch; verify standard notifications,
manual/HA/timeout/history policies, priority, mute, audio import, portrait
and landscape, idle wake/restoration, reconnect and acknowledgement events.
