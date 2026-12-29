# NSPanel app

[![Buy me a coffee](https://img.shields.io/badge/Buy%20me%20a%20coffee-donate-ffdd00?style=for-the-badge&logo=buymeacoffee&logoColor=black)](https://bunq.me/mennovanhout)

Home Assistant on the Sonoff NSPanel Pro 86, natively.

A Flutter app that renders the `custom:nspanel-*` cards from
[NSPanel-cards](https://github.com/mennovanhout/NSPanel-cards) without a browser in the way.
The web cards are careful with the panel's frame budget, but they are passengers: open a
dashboard in the companion app and the WebView is also running the whole HA frontend, and on a
PX30 that is most of the cost. This draws straight to the GPU instead.

**New here?** [TUTORIAL.md](TUTORIAL.md) walks from an empty Home Assistant to a working
panel, and has the short recipe for adding the second, third and fourth one.

## One config, two renderers

The app **reads your Lovelace dashboard from Home Assistant** over the websocket and renders
the `nspanel-*` cards in it. You keep configuring in HA - YAML or the GUI editor, which keeps
working - and the panel follows; edit the dashboard and it reloads on its own. The same
config still works in a browser with the web cards, on a phone or a tablet.

The layout it expects is the one the cards' README recommends: a panel view holding a swipe
card whose children are the pages - `custom:nspanel-swipe-card` from the cards bundle, or
`custom:simple-swipe-card` if you already have it; the app treats either the same and honours
`dots: false` (or `show_pagination: false`) and `start`. A view with no swipe card becomes one page. Cards it does
not know are shown as a marked gap rather than dropped, so you can see what a dashboard is
asking for that this app cannot do.

```yaml
views:
  - type: panel
    cards:
      - type: custom:nspanel-swipe-card
        cards:
          - type: vertical-stack
            cards:
              - type: custom:nspanel-light-card
                entity: light.dining_lights
                title: Dining table
                height: 260
              - type: custom:nspanel-light-card
                entity: light.lounge_lamp
                title: Lounge lamp
                height: 184
                show_presets: false
          - type: vertical-stack
            cards:
              - type: custom:nspanel-climate-card
                entity: climate.living_room
                height: 300
              - type: custom:nspanel-sensors-card
                height: 144
                entities: [sensor.outside_temp, sensor.outside_hum, sensor.wind]
```

### Showing a card only when it applies

Home Assistant's card conditions work here too, in both spellings: `visibility:` on any card,
and the `conditional` card around one. The panel decides them itself, live: a hidden card is
left out of its page or stack, which closes up around it, and a horizontal stack's other cards
share the row, as in the browser.

```yaml
- type: vertical-stack
  cards:
    - type: markdown
      content: The cat still needs feeding
      visibility:
        - condition: state
          entity: input_boolean.cat_fed
          state: "off"
    - type: conditional
      conditions:
        - condition: numeric_state
          entity: sensor.active_notifications
          below: 1
      card:
        type: markdown
        content: No notifications
```

| Condition | Here |
|---|---|
| `state` | `state` or `state_not`, a value or a list; an entity id there stands for its state |
| `numeric_state` | `above`, `below` (strict), a number or an entity |
| `screen` | `media_query` against the panel's screen: `orientation`, `min-`/`max-` `width`/`height`, `aspect-ratio`, `and`, `,`, `not`. A square screen is portrait, as in CSS |
| `user` | the user whose token the panel holds (asked from HA once per connection) |
| `and`, `or` | nested `conditions` |
| no `condition:` | the old form, `entity` with `state` or `state_not` |

A condition it does not know counts as met, so a card is never lost to a newer kind. A page of
the swipe card with a `visibility` of its own is an empty page while it does not hold.

Every card and option is documented in the cards repo's README; this app takes the same ones.
Heights are in logical pixels, which on the panel at stock density are the panel's pixels.

The switch card is the button card's sibling for switches, input booleans and fans: each tile
is lit while its entity is on, and a tap turns it the other way, echoed at once for
`echo_ms` so the tile never shows the old state under a finger.

Hold a switch tile to open native details (`more_info: true`, the default); set
`more_info: false` to disable details. Releasing a hold never also toggles the entity,
and horizontal swipes still belong to the pager. Light entities use the same
capability-aware dialog as light cards: relay lights have only on/off; dimmable lights
keep brightness controls while off. Switches, input booleans and fans initially offer
on/off only. Other domains show their reported state without guessing device controls.
These are small native dialogs, not the full Home Assistant web more-info frontend;
fan speed and a free color picker are not implemented here.

Details follow live HA changes. Missing or unavailable entities can be inspected but
cannot be operated; an `unknown` switch still works, as an assumed-state switch has no
other state to report. A refused on/off command in a switch/input-boolean/fan
dialog leaves it open with an error; a refused tile tap clears its optimistic echo.
Opening and closing details never sends a service call.

**Separate detail target.** Set `detail_entity` on a switch entry to open another
entity on long-press. The original `entity` still determines short-tap commands,
tile state and availability. The target uses the existing native dialog for its
domain: light controls, basic on/off for switches/input booleans/fans, or a
read-only state for other domains. This does not add further domain controls.

```yaml
type: custom:nspanel-switch-card
switches:
  - entity: switch.room_power
    detail_entity: light.room
    name: Room
```

For the single-entity shorthand, put `detail_entity` beside `entity` on the card;
for a grid, configure it per entry in `switches`. A non-empty string is trimmed;
missing, blank or non-string values use `entity`. An explicitly configured target
that is unavailable or missing stays unavailable; commands never fall back to the
original entity. `more_info: false` still disables details. No device relationship
is inferred. Dashboard edits replace cached tile bindings, including detail targets,
without restarting the app. Pending tap feedback from the previous configuration
is discarded. The matching web-card extension opens HA more-info for the same
target; older bundles ignore `detail_entity` and use the original entity.

The sensor and sensors cards take Home Assistant's own `tap_action` (the shape Mushroom
uses), on the card or, on the sensors card, per entry - so a temperature can also be the
button for its radiator. The app runs `toggle` (the tapped reading's entity) and
`perform-action` / `call-service`; the rest (`more-info`, `navigate`, `url`, …) need the
browser and do nothing here. Without a `tap_action`, a tap on a reading does nothing, as
before.

The **clock card** takes a `weather_entity`: the weather now beside the time, with its icon,
temperature, condition and wind.

On the sensors card an entry also takes `state_entity` and `color`: the reading lights up in
that colour (the card's `accent` without one) while that entity is `on`, so the temperature
shows whether its radiator is running.


The **calendar card** (`custom:nspanel-calendar-card`) lists what is coming up from one or
more calendars - bin days, birthdays - with `colors` rules that paint an event by its title,
exactly as the cards README describes. The events come from Home Assistant's calendar
subscription (2026.5 and later), pushed again whenever a calendar changes; on an older Home
Assistant each calendar shows the one next event its state carries (the browser card's REST
fallback needs the browser's session). A tap does nothing here, since there is no more-info
dialog to open.

Home Assistant's own **weather forecast card** (`type: weather-forecast`) renders too, drawn
as the nspanel weather card: `entity`, `name`, `show_current`, `show_forecast`,
`forecast_type` and `forecast_slots` carry over, so a dashboard that already has one needs no
rewrite. Add `show_precipitation: true` to either for the chance and amount of rain under
each hour or day.

The **weather card**'s forecast starts at the hour or day you are in: an hour is dropped when
the next one begins and a day at midnight, also when Home Assistant has sent nothing new
since, and the subscription is taken again after the panel reconnects. `show_current: false`
leaves the title and the forecast alone, for when a sensor of your own shows the
temperature; about `height: 160` is enough (180 with `show_precipitation`).

**Markdown card** (`custom:nspanel-markdown-card`): text you write
yourself, with Home Assistant templates in it. Home Assistant renders the template over the
websocket (`render_template`) and sends it again whenever an entity it reads changes, so the
panel never evaluates Jinja itself. Home Assistant's own `type: markdown` card is drawn the
same way: `content` and `title` carry over and `text_only: true` is `transparent: true`.

| Option | Default | |
|---|---|---|
| `content` | | Markdown, may contain Jinja |
| `title`, `icon` | none | an optional header row |
| `height` | `200` | px; text that does not fit is cut at the bottom |
| `align` | `start` | `center` centres every block, across and down |
| `transparent` | `false` | no card surface, for text straight on the page |
| `accent` | text colour | heading and list-marker colour (hex) |

Markdown here is the part a panel needs: `#`/`##`/`###` headings, `-`/`*` and `1.` lists,
`---`, paragraphs (a single newline is a line break), and `**bold**`, `*italic*`,
`~~strike~~` and `` `code` `` inline. No tables, images, links or HTML. An underscore inside a
word is left alone, so `not_home` and `sensor.living_room` print as written.

Native-only for now: the web cards have no `nspanel-markdown-card` yet, so a browser showing
the same dashboard draws an error where it sits. Home Assistant's own `type: markdown` card
works in both - the browser draws HA's, the panel draws this one.

```yaml
type: custom:nspanel-markdown-card
height: 300
align: center
transparent: true
content: |
  # Je vertrekt over {{ ((as_datetime(state_attr('timer.vertrektimer', 'finishes_at'))
     - now()).total_seconds() / 60) | round(0, 'ceil') | int }} min
  Alles uit, alarm aan, poort op slot
```

The camera card is a doorbell or a driveway as a still, asked for at the card's own size and
replaced about once a second - and only while its page is the one showing and the
screensaver is not up, so a camera on its own page costs nothing the rest of the time. Home
Assistant scales the still. Native-only: `live: true` opens HA's HLS stream (with audio)
instead, still only while on screen; `muted: true` silences it. A browser ignores those
keys and keeps drawing stills. With the **Screensaver** switch and the **Page** number of
the panel's device, a doorbell automation can wake the panel, turn to the camera page and
ring - the cards README has the automation.

`style: pro` on `custom:nspanel-weather-card` draws a full-screen weather page: a big
temperature over a gradient per condition, with the forecast along the bottom. It is native
only; a browser ignores the key and draws the normal card. For pictures instead of gradients,
set `background_url` to a folder Home Assistant serves, such as `/local/weather`, holding your
own `Sunny.png`, `Cloud.png`, `Rain.png`, `Snow.png`, `Thunder.png` and `Star.png`. No artwork
ships with the app. `height` defaults to 480 and `radius` to 0.

The alarm card is the one with a keypad: when the alarm wants a code, arming or disarming
opens one full screen, and a refused code says so and clears. It rings the built-in
`armed`, `disarmed` and `alarm` sounds as the state changes (`sounds: false` to stop it).

`vertical-stack`, `horizontal-stack` and `grid` are rendered as layout, nested as deep as you
like. In a horizontal stack every child is an equal column and keeps its own `height`, so give
them the same one. `grid` takes `columns`; `square` is ignored.

## On/off light cards

The light card follows HA's `supported_color_modes`, matching the web renderer. Relay
lights show state without percentages, dimming gestures or default brightness presets.
Long-press opens an on/off dialog; `long_press: none` disables it. Dimmable lights keep their
controls while off even when HA omits their current brightness. Missing, empty or
unrecognized modes fall back to on/off, and an active `color_mode: onoff` effect temporarily
restricts brightness and color adjustments.

Explicit unsupported presets remain visible but disabled. Scenes and the explicit
`brightness_pct: 0` off preset remain available; effect presets require HA's effect
capability and an entry in `effect_list`. The dialog follows live state and capability
changes and disables actions when the entity becomes unavailable. Opening or closing it
never sends a command, nor does cancelling a drag. There is no new configuration option.

Run `flutter test test/light_capabilities_test.dart test/light_widget_test.dart` for the
capability and interaction regressions. `test/fixtures/light-capabilities.json` mirrors the
web cards' fixtures. Changes to the shared sheet must also pass the complete widget suite.

## Screensaver

After a period without a touch the panel shows a photo and a clock that wanders so nothing
burns in. Any touch wakes it, and so does someone walking up to it - the NSPanel Pro has a
real proximity sensor and the app reads it.

Configure it with a card anywhere in the dashboard. It renders nothing (the web bundle ships a
matching empty card, so Lovelace does not complain either); the app reads it and drops it:

```yaml
- type: custom:nspanel-screensaver
  after: 300                  # seconds without a touch; default 300
  image_url: https://fastly.picsum.photos/id/650/440/440.jpg
  image_refresh: 600          # seconds between new pictures while idle; default 600
  image_fit: contain          # the whole picture, its own shape, black around it (default);
                              # `cover` fills the screen and crops
  clock: true                 # default true
  clock_position: wander      # `wander` (default) moves it every `move_every` seconds;
                              # or a fixed spot: center, top-left, top, top-right, left,
                              # right, bottom-left, bottom, bottom-right
  clock_size: 64              # height of the digits in px, 24-160; the date and the
                              # panel scale with it
  clock_date: true            # the day and date under the time; default true
  hour_24: true               # false for a 12-hour clock: 3:05 pm; default true
  move_every: 60              # seconds between clock positions while it wanders; default 60
  frost: true                 # frosted panel behind the clock; default true
  weather: weather.home       # the weather with the clock: condition and temperature now;
                              # no default (no weather)
  weather_forecast: true      # ...and today's high, low and chance of rain; default true
  sleep: false                # turn the backlight fully off while the screensaver runs
  sleep_after: 0              # ...this many seconds into it (0 = at once, the photo is
                              # skipped; 600 = ten minutes of photo, then dark)
  wake_on_proximity: true     # default true
  proximity_delta: 12         # how far the reading must move from its resting level
  # proximity_below: 30       # or wake on an absolute reading instead (no default)
  # proximity_above: 90
```

Every option, in one place:

| Option | Default | |
| --- | --- | --- |
| **When** | | |
| `after` | `300` | seconds without a touch before it starts; 10 at the least |
| **The picture** | | |
| `image_url` | none (black) | any URL that returns an image; one that returns a random image each time is ideal |
| `image_refresh` | `600` | seconds between new pictures while it runs; 30 at the least |
| `image_fit` | `contain` | `contain` shows the whole picture with black around it; `cover` fills the screen and crops |
| **The clock** | | |
| `clock` | `true` | `false` hides the time and the date |
| `clock_position` | `wander` | `wander` moves it every `move_every` seconds; or a fixed spot: `center`, `top-left`, `top`, `top-right`, `left`, `right`, `bottom-left`, `bottom`, `bottom-right` |
| `move_every` | `60` | seconds between spots while it wanders; 10 at the least |
| `clock_size` | `64` | height of the digits in px, 24-160; the date, the weather and the panel scale with it |
| `clock_date` | `true` | the day and date under the time |
| `hour_24` | `true` | `false` for a 12-hour clock, 3:05 with a small am/pm, as on the clock card |
| `frost` | `true` | the frosted panel behind the clock; `false` for the text alone |
| **Weather** | | |
| `weather` | none | a `weather.*` entity: the condition and the temperature now, under the date |
| `weather_forecast` | `true` | with `weather`: today's high and low, and the chance and amount of rain when there is any |
| **Sleep** | | |
| `sleep` | `false` | turn the backlight fully off while it runs; walking up or Home Assistant turns it back on |
| `sleep_after` | `0` | seconds of picture before the backlight goes off; `0` is at once |
| **Waking up** | | |
| `wake_on_proximity` | `true` | someone walking up wakes it; touch always does |
| `keep_awake_on_proximity` | `false` | also hold the screensaver off while someone is near; off, walking past changes nothing |
| `proximity_delta` | `12` | how far the sensor must move from its resting level; 15% of that level is the floor, so a panel that rests at 400 needs 60 |
| `proximity_below` | none | wake when the reading drops below this, instead of the learned level |
| `proximity_above` | none | wake when the reading rises above this, instead of the learned level |

`after`, `sleep`, `sleep_after` and `proximity_delta` can also be set per panel from its device
page in Home Assistant (**Idle timeout**, **Sleep**, **Sleep after**, **Wake sensitivity**);
what is set there wins over this card for that one panel.

The same keys also go under `screensaver` in a pushed `setup.json`, which is the right place
when different panels want different pictures; the dashboard card wins when both exist.

**Weather on the screensaver.** `weather:` names a weather entity, and the clock's panel gets
a line under the date with the condition and the temperature now and, with
`weather_forecast`, today's high and low and the chance and amount of rain when there is any.
It scales with `clock_size` and moves with the clock. With `clock: false` the panel shows the
weather on its own. The forecast is one subscription for as long as the screensaver is up.

**Panel settings from Home Assistant.** The dashboard card is the config for every panel that
shows that dashboard. When one panel wants something else - the hallway sleeps sooner, the
bedroom never - open the panel's device page in Home Assistant: under *Configuration* it has
**Idle timeout**, **Sleep**, **Sleep after** and **Wake sensitivity**. What you set there wins
over the dashboard card for that one panel, is kept on the panel, and shows the effective
value otherwise, so the entity always tells you what the panel is doing. **Use dashboard
settings** drops the overrides. Nothing has to be typed on the wall and nothing goes through
adb; the only thing the setup screen (two-finger hold) still needs is the MQTT broker itself,
which has to exist before Home Assistant can see the device.

**Display ownership and input safety.** The native app observes touches before Flutter,
including touches in detail dialogs. Automatic sleep waits until every finger is up
and then starts the full idle interval. A stationary finger counts as activity. Setup
is exempt; when another app is foreground, Android/that app owns the display. The
screensaver is above all app dialogs and waking preserves the page and open dialog.

For direct display-off after 15 seconds, use `after: 15`, `sleep: true`, and
`sleep_after: 0`. The existing MQTT/HA **Sleep after** setting can later add a visible
screensaver interval; changing it does not wake a display that is already dark.
Turning **Sleep** off while dark reveals the screensaver. Neither telemetry nor HA
state updates reset the idle timer. Configuration overrides keep their usual precedence.

The native-only option `keep_awake_on_proximity: true` (default false) also inhibits
idle while the sensor detects proximity. Use `proximity_above` or `proximity_below`
for a calibrated absolute threshold; otherwise a resting baseline is learned.
Entry requires two readings; release uses 20% hysteresis and 500 ms debounce.
Unchanging sensor values do not expire. A hand held near the panel is not learned
as the new baseline. This is short-range proximity, not room occupancy sensing.
A forced screensaver command suppresses an already-present hand until it leaves
and approaches again. Touch and an explicit wake command can still wake immediately.

Every physical screen wake starts a fixed 500 ms touch guard, including proximity,
remote wake and a cold app start with the screen lit. A gesture begun during the
guard is swallowed through its final release, including extra fingers and long
presses. A new gesture at 500 ms can operate normally; no extra first tap is required.
Waking a visible screensaver similarly consumes its wake gesture. A screen-off event
cancels a forwarded gesture rather than committing its slider value. The guard does
not add permissions, dashboard options or MQTT topics.

Use exactly one display controller: disable competing custom sleep and wake modules
in external panel tools when enabling native ownership. Keep their launcher/watchdog
functions if needed. Android's own screen timeout setting is left alone. While the configured
dashboard owns an awake display, a native display wake lock prevents Android's
timeout from bypassing gesture and proximity activity. It does not wake the screen
and is released on screen-off, app handoff, disabled ownership or destruction;
this also covers panel firmware that drops the window's keep-screen-on lock after wake. The
native sleep backend still needs local ADB; if it fails, the visible screensaver
remains and the app logs the failure instead of claiming that the backlight is off.

**Auto brightness.** The same device page has **Auto brightness** with a minimum, a maximum
and a daylight point: at 0 lx the screen sits at the minimum, at the daylight point (500 lx by
default, a bright room) and above at the maximum, and in between the level follows the log
of the reading, which is how eyes work. The reading is smoothed and the screen only moves in
steps, so a cloud does not make it flicker; moving the **Screen brightness** slider by hand
turns auto off, like a phone. A panel that never sees the sun wants a lower daylight point
so it still reaches its maximum. The same keys go under `brightness` in `setup.json`:
`{ "auto": true, "min": 20, "max": 255, "daylight_lux": 500 }`.

**Text size.** A panel across the room can be hard to read. **Text size** on the device page
scales the text on every card, sheet and keypad from 80% to 140%, and changes as you move it.
It is also on the setup screen, for a panel without MQTT, and `"text_size": 120` in
`setup.json` sets it from a file. Small text grows the most and big numbers stay as they are.
At 140% a card can need about 20 px more `height`. The screensaver has `clock_size` of its own
and is left alone.

**Close popups after.** The page a long-press opens closes itself after this many seconds
without a touch (30 by default, 0 is never); a finger resting on the slider holds it open. Also
`"popup_timeout": 30` in `setup.json`.

**Return to dashboard after.** Seconds another app may have the screen before the dashboard
comes back by itself; 0, the default, is never. It is for panels that keep Sonoff's launcher as
home (see Start on boot), so a stray Home press does not leave the launcher's menu on the wall.
The panel's own screensaver and sleep do not count as away. Also `"return_after": 30` in
`setup.json`.

**Language.** The panel speaks English, Nederlands, Deutsch or Čeština: every card, sheet, keypad, the
screensaver's date and the setup screen. By default it follows Home Assistant - the language in
the profile of the user whose token the panel has, or HA's system language when that user never
picked one - and changes as soon as the profile does. Any other language falls back to English.
**Language** on the device page pins one panel to a language regardless (`Home Assistant` follows
again), and `"language": "nl"` in `setup.json` does the same from a file. Like the text size it is
the panel's own: **Use dashboard settings** leaves it alone. Names you gave things in HA or in the
dashboard (`name`, `on_text`, `confirm_text`, preset names) are shown as you wrote them.

**Sleep.** With `sleep: true` the screensaver turns the LCD backlight fully off - not the
"Screen brightness" entity's 0, which on this panel is the driver's floor of 10/255 and still
glows in a dark room - and turns it back on for anything that wakes the screensaver: someone
walking up (the proximity sensor keeps reading in the dark), the **Screensaver** switch in Home
Assistant, or the `wake` command to the panel. A touch may or may not, depending on whether
the firmware wakes on touch; walk up instead. `sleep_after` keeps the photo up for that many
seconds first, so a panel can be a picture frame in the evening and dark overnight. Under the
hood the app puts the panel to sleep through its own adb daemon, the same path the updater
uses, and holds a partial wake lock while dark so the sensor and the MQTT connection stay
alive; if adb is not there the photo simply stays on and the log says why. The backlight is
part of what the proximity sensor reads, so the resting level is learned again once the
screen is dark; otherwise its going off would count as somebody walking up.

The clock wanders by default so that nothing sits on the same pixels all night. A fixed
`clock_position` is the choice when the photo has a spot for it; the panel's LCD does not
burn in the way an OLED would, so the wandering is a precaution rather than a necessity.

**Proximity.** The sensor reports a graded value at ~10 Hz, not near/far, and which way it moves
when someone approaches depends on the unit. Its resting level depends on the wall it hangs on
(58 on one wall in this house, 410 on another), its noise grows with that level, and the
display's own light reaches it, so the level shifts when the dark photo replaces the bright
dashboard. So the app ignores the first two seconds of the screensaver, takes the next two as
the resting level, and wakes when two readings in a row depart from it by `proximity_delta`
or 15% of the resting level, whichever is more. The setup screen (two-finger hold) shows the live value; watch
it as you walk up, and if you would rather be explicit, `proximity_below: 30` or
`proximity_above: 90` wake on an absolute threshold instead.

**The frosted clock is the one `BackdropFilter` in this app**, the exact thing the cards avoid
on this GPU. It is affordable here because nothing else is happening: the blur re-rasterises
only while the clock slides once a minute. `frost: false` if it ever stutters. Pictures are
decoded at the panel's size, not the photo's, and the previous one is evicted before the next
is fetched, so a stream of large photos does not grow memory.

## Install

Every push builds an APK on GitHub Actions — the **Actions** tab, latest run, under
Artifacts, `nspanel-app-arm64`. The panel is arm64; that is the only one it needs. Or build
it yourself:

```bash
flutter build apk --release --split-per-abi
adb connect <panel-ip>:5555
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Enabling adb on the panel, and everything after this, is walked through step by step in
[TUTORIAL.md](TUTORIAL.md).

First launch asks for the Home Assistant URL, a long-lived access token (profile → Security →
bottom of the page), and optionally which dashboard (its `url_path`; empty for the default).
The token is stored on the panel only. To get that screen back later, hold **two fingers**
still on the dashboard for a second - a gesture no card uses, so it cannot fire one by
accident - or from your desk:

```bash
adb shell am force-stop nl.mennovanhout.nspanel
adb shell am start -n nl.mennovanhout.nspanel/nl.mennovanhout.nspanel_app.MainActivity --ez setup true
```

### Provisioning without a keyboard

A wall panel has no comfortable way to type a 180-character token, so the app also takes its
settings from a file you push over adb. Write `setup.json` on your computer:

```json
{ "url": "http://10.0.0.2:8123", "token": "eyJ...", "dashboard": "" }
```

then push it into the app's own directory (no storage permission needed) and launch:

```bash
adb push setup.json /sdcard/Android/data/nl.mennovanhout.nspanel/files/setup.json
adb shell monkey -p nl.mennovanhout.nspanel -c android.intent.category.LAUNCHER 1
```

The app reads it once, saves the settings, and deletes the file. Delete `setup.json` from your
computer too; it has your token in it. A later file is a **partial** update — only the keys in
it change — which is how you re-point a panel at a different dashboard, or adjust its
screensaver, from your desk without re-entering the token. The full set of keys is `url`,
`token`, `dashboard`, `name`, `mqtt`, `tts_engine`, `screensaver`, `feedback`, `brightness`,
`text_size`, `language`, `return_after`, `popup_timeout`, `voice` and `volumes`.

### Touch feedback

Every touch-down clicks, and buzzes if the panel has a motor. The click is the built-in
`pop` through a SoundPool, the one Android path that plays within the touch's own frame
(a media player takes a tenth of a second to start, which reads as lag, not feedback). Both
are on by default; turn either off or set the click's volume in `setup.json`:

```json
{ "feedback": { "sound": true, "vibrate": true, "volume": 0.5 } }
```

### Start on boot

The app comes back up by itself after a power cut, and after it has updated itself. Nothing
to enable. If you also want it to be the panel's home screen, so nothing else ever shows
and a stray Home press lands on the dashboard, there is a disabled `Home` alias you can
switch on from your desk:

```bash
adb shell pm enable nl.mennovanhout.nspanel/nl.mennovanhout.nspanel_app.Home
adb shell cmd package set-home-activity nl.mennovanhout.nspanel/nl.mennovanhout.nspanel_app.Home
```

The stock launcher stays installed; `set-home-activity l.l/l.l` (its package is `l.l`) puts
it back.

**Panels with relays or the Matter bridge: leave the stock launcher as home.** On those, Sonoff's
launcher is also what runs the relays and the Matter bridge, so replacing it as home screen
makes them disappear from Home Assistant and the eWeLink app. Use **Return to dashboard after**
instead (see Panel settings, or `"return_after": 30` in `setup.json`): when anything else has had the
screen that many seconds - the launcher's menu after a stray Home press - the app puts itself
back in front, and the launcher keeps running underneath.

### Updating

Once the panel is a Home Assistant device (next section) it has an **update entity**: HA
shows "0.3.0 available" with the release notes and an Install button, and the panel
downloads the APK from this repo's GitHub Releases and installs it on its own - no adb, no
one at the panel. Four panels are four Install buttons, or one automation.

How it can do that: the NSPanel Pro ships with adb listening on its own port 5555 with
authentication off (`ro.adb.secure=0`), so the app talks the adb protocol to
`127.0.0.1:5555` and runs `pm install -r` on itself, exactly what you would do from your
desk. The install kills the running app; a broadcast receiver starts the new one, so from HA
it looks like a ten-second reboot. The setup screen (two-finger hold) shows the installed
version and has the same Update button, and the panel checks GitHub half a minute after
start and every six hours.

Releases come from a tag: `git tag v0.3.0 && git push --tags` and the `Release` workflow
builds the APK and attaches it. **The signing key matters:** Android only installs an update
over an app signed with the same key, so the workflow signs with the keystore in the
repository secrets (`KEYSTORE_B64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`) and
refuses to run without them, and a dev machine signs with the same key through
`android/key.properties` (gitignored). An APK you build without it is signed with your
debug key and installs fine - but a release will not install over it; uninstall first.

The panel is Android 8.1; the build targets API 24 and up. On the Mali-G31 the Flutter engine
falls back from Impeller to Skia on its own (it says so in logcat at startup, worded as an
"opt-out"); nothing to configure, and that is the renderer every measurement here was made on.

## The panel as a Home Assistant device

Give the app your MQTT broker and it registers itself through MQTT discovery: one device,
"NSPanel Dining" or whatever you name it, with these entities.

| Entity | What |
| --- | --- |
| `sensor` Proximity | the graded reading, once a second at most |
| `binary_sensor` Presence | somebody at the panel, from a learned resting level (`proximity_delta`) |
| `sensor` Illuminance | lux, from the light sensor |
| `binary_sensor` Screensaver | whether the wallpaper is showing right now |
| `switch` Screensaver | put the panel to sleep or wake it from an automation |
| `number` Page | which page is showing; set it to turn the page |
| `number` Screen brightness | 0–255 |
| `number` Volume | speaker, 0–100 |
| `number` Notification volume, Speech volume, Assistant sounds volume | the mix on top of Volume, in percent of it: sounds and audio files (notify, the alarm card), spoken words (announcements and the assistant's answers), and the assistant's own sounds |
| `notify` Announce | `notify.send_message`: text is spoken; a URL, an HA path, a media-browser file or a built-in sound is played |
| `update` App | the installed and latest version, release notes, and Install (see Updating) |
| `number` Idle timeout, `switch` Sleep, `number` Sleep after, `number` Wake sensitivity | the screensaver's `after`, `sleep`, `sleep_after` and `proximity_delta`, changeable from HA (see Panel settings) |
| `switch` Auto brightness, `number` minimum / maximum / daylight | the screen follows the light sensor (see Panel settings) |
| `number` Text size | 80-140%, everything but the screensaver (see Panel settings) |
| `number` Close popups after | seconds before a long-press page closes itself; 0 is never (see Panel settings) |
| `number` Return to dashboard after | seconds before the app comes back in front of another app; 0 is never (see Panel settings) |
| `select` Language | Home Assistant (follow it), English, Nederlands, Deutsch or Čeština (see Panel settings) |
| `button` Use dashboard settings | drops every override; the dashboard card is the config again |
| `button` Stop audio | |
| `sensor` Voice | `off`, `idle`, `listening`, `thinking` or `responding` (see Voice) |
| `button` Start conversation | talk to Assist without the wake word (see Voice) |
| `switch` Voice assistant | the microphone on or off (see Voice) |
| `select` Wake word | Off (the button only), your own models, or ESPHome's Okay Nabu, Hey Jarvis, Hey Mycroft and Alexa (see Voice) |
| Wi-Fi signal, SoC temperature, slow frames, app version, last touch | diagnostics |

Availability is an MQTT will, so the device goes unavailable the moment the panel drops off.

Configure it in `setup.json` (the token line can be left out when it is already stored):

```json
{
  "name": "NSPanel Dining",
  "mqtt": { "host": "10.0.0.2", "port": 1883, "username": "mqtt", "password": "YOUR-MQTT-PASSWORD" },
  "tts_engine": ""
}
```

or on the setup screen. The MQTT client is hand-rolled and QoS 0 with retained state, tested
against a fake broker the same way the HA client is.

**Announcements.** `notify.send_message` with a message speaks it: the app asks Home
Assistant's own TTS engine for the audio (`/api/tts_get_url`), so the voice is whichever you
have configured, and nothing is synthesised on the panel. Leave `tts_engine` empty to use the
first engine HA lists, or name one, e.g. `tts.google_en_com`. Try it from Developer tools →
Actions:

```yaml
action: notify.send_message
target:
  entity_id: notify.nspanel_dining_announce
data:
  message: The washing machine is done
```

A message that names audio is played instead of spoken:

| Message | Plays |
| --- | --- |
| `sound:doorbell` | one of the built-in sounds, listed below |
| `/local/sounds/bell.mp3` | a file in Home Assistant's `www` folder |
| `media-source://media_source/local/bell.mp3` | a file from HA's media browser, resolved through HA |
| `https://…/bell.mp3` | any URL |

JSON works too, and adds two things: `wake` brings the panel out of the screensaver first,
and `volume` sets the speaker for this announcement. Spoken text goes under `message`, a file
under `url`, a built-in sound under `sound`:

```yaml
message: '{"message": "Dinner is ready", "wake": true, "volume": 60}'
```

A doorbell, then, is one automation:

```yaml
alias: Doorbell on the panels
triggers:
  - trigger: state
    entity_id: binary_sensor.doorbell
    to: "on"
actions:
  - action: notify.send_message
    target:
      entity_id: notify.nspanel_dining_announce
    data:
      message: '{"sound": "doorbell", "wake": true, "volume": 80}'
```

The same JSON can be published straight to `nspanel/<id>/say/set`.

**The built-in sounds.** All synthesised (`tool/sounds.py`), so there is nothing to license
and nothing to host; an unknown name is logged with this list. Warm rather than clinical:
mallet and slightly detuned voices, soft attacks, a little room. `alarm` and `ring` are the
loud ones; `battery`, `goodnight`, `pop` and `heard` are deliberately quiet.

| Sound | What it is |
| --- | --- |
| `doorbell` | ding-dong |
| `chime` | one bell |
| `notify` | two soft notes, a plain notification |
| `pop` | a click, for a button |
| `alert` | three beeps |
| `warning` | two falling tones, twice: a door left open, a leak |
| `alarm` | a siren, three seconds: smoke, intrusion |
| `armed` | three rising notes |
| `disarmed` | three falling notes |
| `success` | a rising arpeggio: something completed |
| `error` | two soft falling notes: something failed |
| `knock` | three knocks on wood |
| `ring` | a phone ringing |
| `timer` | a kitchen timer |
| `laundry` | a little tune: the washer is done |
| `door_open` | a short slide up |
| `door_close` | a short slide down |
| `battery` | two quiet low notes |
| `morning` | a gentle rising phrase |
| `goodnight` | a slow falling phrase, quiet |
| `listen` | a warm rising pling: the assistant is listening |
| `heard` | one soft low note: got it |
| `oops` | a gentle falling pair: that did not work |

**Screen brightness** needs the `WRITE_SETTINGS` permission, which Android grants only by a
one-time toggle on the panel - or from your desk:

```bash
adb shell appops set nl.mennovanhout.nspanel WRITE_SETTINGS allow
```

Until it is granted, the brightness entity reads but does not write.

There is no MQTT `media_player` platform in Home Assistant, so this does not make the panel
one; announcements, chimes and a volume slider are what a small mono speaker is for. A real
`media_player` entity would come from a DLNA renderer inside the app, which HA discovers on
its own - a separate piece of work.

## Voice

The panel can be a voice satellite for Home Assistant's Assist: say the wake word, ask, and
the answer comes out of the panel's speaker. The wake word runs on the panel itself, a
[microWakeWord](https://github.com/kahrendt/microWakeWord) model like the ones ESPHome voice
devices use, so **no audio leaves the panel until it hears the wake word**. After that the
panel streams the microphone to HA through the websocket it already has (`assist_pipeline/run`),
and HA does the rest with whatever pipeline you set up: speech-to-text, the conversation
agent (an LLM, or HA's own intents), and text-to-speech.

It is a client of Assist, not an Assist satellite device: HA does not list the panel under
Voice assistants, and there is no `assist_satellite` entity. The panel's own MQTT entities
stand in for it: a **Voice** sensor with what it is doing, a **Start conversation** button,
a **Voice assistant** switch and a **Wake word** select.

**Several devices, one answer.** When more than one device hears the wake word, only one
answers. The panel tells HA which wake word woke it (the model JSON's `wake_word`, as is),
and HA lets the first device through and refuses the rest for two seconds. This works with
the other panels and with any ESPHome voice device that uses the same model. A panel that
was too late shows nothing and plays nothing. Note that the first device is not
necessarily the nearest one.

**The wake word** is picked on the device page. Out of the box the select has ESPHome's own
models (Okay Nabu, Hey Jarvis, Hey Mycroft, Alexa: the ones the Home Assistant Voice
Preview Edition uses, fetched from ESPHome's GitHub when picked), plus every model of your
own you named in setup.json, and Off for the button only. A model you train yourself goes
on HA as below.

**1. The model on HA.** Put the trainer's two files, the `.tflite` and the `.json` next to
it, in Home Assistant's `/config/www/wakewords/`, and check that
`http://<ha>:8123/local/wakewords/hey_sammy.json` opens in a browser. `/local` needs no login.
The panel reads `model`, `micro.probability_cutoff` and `micro.sliding_window_size` from the
JSON, downloads the model once and keeps it; it only downloads it again when HA says the file
changed.

**2. setup.json:**

```json
{
  "voice": {
    "wake_word": "/local/wakewords/hey_sammy.json",
    "pipeline": "",
    "status_entity": "input_select.assistant_status"
  }
}
```

| Key | Default | What |
| --- | --- | --- |
| `enabled` | `true` | the microphone; also the Voice assistant switch on the device page |
| `wake_word` | none | the model's JSON; without one only the Start conversation button works. The Wake word select changes it |
| `wake_words` | none | more JSONs of your own for the select, e.g. `["/local/wakewords/hey_panel.json"]` |
| `name` | `Assist` | the assistant's name at the top of the conversation screen, e.g. `Sammy AI` |
| `pipeline` | HA's preferred | an Assist pipeline id (Developer tools, or `assist_pipeline/pipeline/list`) |
| `status_entity` | none | an `input_select` with the options `idle`, `listening`, `thinking`, `responding` that the panel keeps up to date, for dashboards or other systems; skipped when HA has no such entity |
| `cutoff` | the JSON's | the detection threshold, 0-1, for tuning |
| `sounds` | `true` | the assistant's own sounds: `listen` when it starts listening, `heard` when you stopped talking, `oops` when something failed |

No `voice` block, no microphone.

**3. The microphone permission.** The first start asks for it on screen; tap Allow once. Or
from your desk:

```bash
adb shell pm grant nl.mennovanhout.nspanel android.permission.RECORD_AUDIO
```

**How a conversation goes.** The wake word wakes the screen, plays the chime, and the
conversation screen fades in over everything: an orb in the colour of what it is doing
(cyan listening, magenta thinking, amber answering), what it heard you say, and the answer
as text. It stays a few seconds after the answer so you can read it; a tap anywhere ends the
conversation at once. The panel streams until HA hears you stop (or 15 seconds pass), then
shows `thinking` while HA works.
While the answer plays, the wake word is off, so the panel does not wake itself with its own
voice. When the agent asks something back, the panel listens again without a wake word, in
the same conversation. A wake word within five minutes of the last answer continues that
conversation too.

**Volumes.** Volume on the device page is the speaker; three more set the mix on top of
it, so an answer can be louder than a doorbell, or the listening pling quieter than both:
Notification volume (built-in sounds and audio files), Speech volume (announcements and
the assistant's answers) and Assistant sounds volume (default 70%). Also in setup.json:

```json
{ "volumes": { "notifications": 100, "speech": 100, "assistant": 70 } }
```

**Tuning.** Once a minute the log has the highest probability the model reached
(`adb logcat -s flutter | grep "wake word peak"`). Read it in silence, with the TV on, and
when you say the wake word: the cutoff belongs between the noise and you. Missed wake words:
a lower `cutoff`. Wake-ups from the TV: a higher one.

## Motion

Four moments animate, and only those: cards rise into place when a page first shows (fade
and a 14px lift, 60 ms apart); the screensaver fades in over the dashboard; it fades out
again, with touches reaching the dashboard the moment the fade starts rather than when it
ends; and a new photo crossfades over the old with a soft push, the first one fading in
rather than popping when its bytes land.

All of it is opacity and transform, each a one-off - the same budget the cards keep, because
the panel is the reason this app exists. Nothing runs continuously, and nothing animates
while you are dragging a card.

**The first swipe.** Skia compiles a shader the first time a draw op reaches this GPU, and
on the panel that was 150–270 ms per frame the first time a page was swiped in, on top of
building the page inside the gesture. So the pages next to the one on screen are built
ahead of time, without their entrance animation, and a second after load the app swipes
through every page once, hidden, to spend the compile time while nothing moves. After a
normal launch the first swipe now has no slow frame; after a fresh install, when Android's
shader cache is empty, one survives, and the next launch is clean. The **Slow frames**
diagnostic counts frames over 33 ms since launch, and `adb logcat -s flutter` names each
one with its build and raster time, so lag is a number you can chart in HA.

## What carries over from the web cards, and what does not

The rules that make the web cards feel right on this hardware are decisions, not web code,
and they are all here: no service call until the finger lifts, the local value winning for
`echo_ms` after a change, the bulb's colour clamped into a readable band, a scene at `unknown`
not being "broken", a button that acknowledges a tap the state will never confirm. The
websocket client is a port of the one verified against a fake HA in the cards repo, and is
tested the same way here (`flutter test`).

Not here: Home Assistant's more-info dialog. Where the web cards open it, this app opens the
card's own sheet (climate) or does nothing (read-only cards; a `tap_action` on the sensor
cards still runs `toggle` and `perform-action`). And only these fifteen card
types render; this is a panel, not a browser.

## License

MIT, Copyright (c) 2026 Menno van Hout. You can use, change and share this freely, including
commercially, as long as the copyright notice and the [LICENSE](LICENSE) stay with every copy.

## Layout

```
lib/ha/          Home Assistant websocket, entity state with a notifier per entity
lib/mqtt/        MQTT 3.1.1 client (hand-rolled) and the HA-discovery bridge
lib/update/      GitHub Releases check, and an adb client for installing over 127.0.0.1:5555
lib/audio/       the speaker: TTS via HA, URLs, media-browser files, built-in sounds
lib/config/      settings (url, token, dashboard, mqtt, ...), Lovelace -> pages, screensaver
lib/ui/          the shared drag surface, the long-press sheet, the pager, screensaver, setup
lib/cards/       one file per card, plus the registry that maps type -> widget
lib/util/        colour clamp, icon lookup, number formatting, the panel's sensors
assets/sounds/   the built-in sounds, generated by tool/sounds.py together with lib/audio/sounds.dart
test/            colour, config parsing, the HA protocol and MQTT against fakes
```

### Swap tap and hold actions

Light cards and switch cards support `swap_press_actions: true` (default
`false`). Tap opens details; hold performs the usual power action exactly once.
For a switch list, each entry may override the card setting with a boolean.
`detail_entity` still selects only the detail target; power uses the original
entity. Light `long_press: none` and switch `more_info: false` still disable
only the detail action, including when it moves to tap. Dragging and presets
keep their existing actions. Unavailable devices cannot send power commands.

```yaml
type: custom:nspanel-light-card
entity: light.example
swap_press_actions: true
long_press: sheet
show_presets: false
```
