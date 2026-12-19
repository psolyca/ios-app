# Build 357: camera navigation and intercom foundation

## Camera page
Add a second Lovelace view to the same dashboard. For example (append to the existing `views:` list, don't replace the entire dashboard):
```yaml
- title: Камеры
  path: cameras
  type: masonry
  cards:
    - type: picture-entity
      entity: camera.front_door
      camera_view: live
      show_name: true
      show_state: false
    - type: picture-entity
      entity: camera.driveway
      camera_view: live
      show_name: true
      show_state: false
```
Replace the camera entity IDs with real HA entities. Swipe left/right to navigate adjacent views, including in kiosk mode. Vertical scrolling remains available. Camera streams stop when the camera page is left; double tap a camera to open its native fullscreen viewer and double tap the video again to close it. Explicit Lovelace double_tap_action takes precedence. The existing fullscreen button remains.

## Intercom
Use the existing authenticated local push channel while the app is running in the foreground. An incoming call creates an app-local overlay above dashboard/settings/camera fullscreen, holds the active brightness, and plays the default notification sound. It does NOT wake a genuinely locked device or appear over other apps.

Test with a real camera entity and no lock automation attached:
```yaml
action: notify.mobile_app_ipad_test
data:
  message: command_intercom_show
  data:
    id: demo-doorbell-001
    camera: camera.front_door
    title: Домофон
    timeout: 60
```
Dismiss remotely:
```yaml
action: notify.mobile_app_ipad_test
data:
  message: command_intercom_end
  data:
    id: demo-doorbell-001
```
IDs must be unique for each call. Timeout is clamped to 10–180 seconds. Duplicate/overlapping call messages are ignored. The overlay closes on timeout, matching end, connection loss, authentication changes or app backgrounding.

The "open door" button takes two deliberate taps within five seconds. The panel sends a local HA event `ha_dashboard_intercom_action` with `call_id`, `camera`, `action` (open/answer/end) and `panel`. It never unlocks a relay directly and does not queue or retry an open event. Listen for this event in Developer Tools first. Only associate a real lock with it after the HA automation checks a unique active matching call ID, live call state, expected panel and camera, and one-time handling. Do not use the example call to operate a real lock. The actual Hikvision Call state values, camera entity, and relay/button destinations need checking on the user's system; idle alone is known.

Two-way audio is an optional native-provider interface; no provider installed in this build. The answer button is disabled until a working provider is available. Preview video stays muted, the microphone is not captured, and no credentials or arbitrary service calls are accepted from the notification. A later provider needs locally authenticated audio transport, permission handling, and real-device validation (Hikvision DS-KD8003-IME1 and iOS 12.5.8). No WAN port changes required.

## Hardware checks
- Swipe in both directions in kiosk mode; vertical scrolling and switches unchanged.
- Verify streams stop when leaving camera view, double tap fullscreen then double tap return.
- Call overlay over settings/fullscreen; video and notification sound; timeout and end command; no auto-unlock.
- Observe HA event for double-confirmed open with no lock automation, and verify no event on single tap.
- Confirm normal alerts, screen dimming, authentication, and Russian settings remain functional.
