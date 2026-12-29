import 'package:flutter/widgets.dart';

/// The languages the panel speaks. English is the fallback for everything
/// else Home Assistant might be set to.
enum Lang { en, nl, de, cs }

/// `nl`, `nl-BE`, `de_AT`, `en-GB` -> the language; anything we do not speak
/// -> null, so the caller can fall through to the next source.
Lang? langFromCode(String? code) {
  final c = (code ?? '').trim().toLowerCase();
  if (c.isEmpty) return null;
  final base = c.split(RegExp('[-_]')).first;
  for (final l in Lang.values) {
    if (l.name == base) return l;
  }
  return null;
}

/// Every word the panel draws, in all four languages side by side, so a
/// missing translation is visible in review rather than at the wall.
///
/// Read it with [L.of] inside a build: that also rebuilds the widget when the
/// language changes. Without an [L] above (widget tests), it is English.
class Strings {
  const Strings(this.lang);
  final Lang lang;

  static const en = Strings(Lang.en);
  static const nl = Strings(Lang.nl);
  static const de = Strings(Lang.de);
  static const cs = Strings(Lang.cs);
  static Strings of(Lang l) => switch (l) {
    Lang.en => en,
    Lang.nl => nl,
    Lang.de => de,
    Lang.cs => cs,
  };

  String _t(String en, String nl, String de, String cs) => switch (lang) {
    Lang.en => en,
    Lang.nl => nl,
    Lang.de => de,
    Lang.cs => cs,
  };

  // ---- shared states -------------------------------------------------------

  String get unavailable =>
      _t('Unavailable', 'Niet beschikbaar', 'Nicht verfügbar', 'Nedostupné');
  String get unknown => _t('Unknown', 'Onbekend', 'Unbekannt', 'Neznámé');
  String get missing => _t('Missing', 'Ontbreekt', 'Fehlt', 'Chybí');
  String get on => _t('On', 'Aan', 'An', 'Zapnuto');
  String get off => _t('Off', 'Uit', 'Aus', 'Vypnuto');
  String get turnOn => _t('Turn on', 'Aanzetten', 'Einschalten', 'Zapnout');
  String get turnOff => _t('Turn off', 'Uitzetten', 'Ausschalten', 'Vypnout');
  String get stateOpen => _t('Open', 'Open', 'Offen', 'Otevřeno');
  String get stateClosed => _t('Closed', 'Gesloten', 'Geschlossen', 'Zavřeno');
  String get loading => _t('Loading…', 'Laden…', 'Laden…', 'Načítání…');
  String get connecting => _t('Connecting…', 'Verbinden…', 'Verbinde…', 'Připojování…');
  String get commandFailed =>
      _t('Command failed', 'Opdracht mislukt', 'Befehl fehlgeschlagen', 'Příkaz selhal');

  /// An entity state HA sends as a raw id (`not_home`, `above_horizon`):
  /// the common ones translated, the rest as they come, made readable.
  String state(String raw) {
    final hit = switch (raw) {
      'on' => on,
      'off' => off,
      'open' => stateOpen,
      'closed' => stateClosed,
      'opening' => coverOpening,
      'closing' => coverClosing,
      'unavailable' => unavailable,
      'unknown' => unknown,
      'home' => _t('Home', 'Thuis', 'Zuhause', 'Doma'),
      'not_home' => _t('Away', 'Afwezig', 'Abwesend', 'Pryč'),
      'locked' => _t('Locked', 'Vergrendeld', 'Verriegelt', 'Zamčeno'),
      'unlocked' => _t('Unlocked', 'Ontgrendeld', 'Entriegelt', 'Odemčeno'),
      'locking' => _t('Locking', 'Vergrendelen', 'Verriegeln', 'Zamykání'),
      'unlocking' => _t('Unlocking', 'Ontgrendelen', 'Entriegeln', 'Odemykání'),
      'jammed' => _t('Jammed', 'Geblokkeerd', 'Blockiert', 'Zaseknuto'),
      'idle' => _t('Idle', 'Inactief', 'Inaktiv', 'Nečinné'),
      'playing' => mediaPlaying,
      'paused' => mediaPaused,
      'standby' => _t('Standby', 'Stand-by', 'Standby', 'Pohotovost'),
      'buffering' => _t('Buffering', 'Bufferen', 'Puffern', 'Načítání'),
      'cleaning' => _t('Cleaning', 'Schoonmaken', 'Reinigt', 'Uklízí'),
      'docked' => _t('Docked', 'Gedockt', 'Angedockt', 'V doku'),
      'returning' => _t('Returning', 'Keert terug', 'Kehrt zurück', 'Vrací se'),
      'charging' => _t('Charging', 'Opladen', 'Lädt', 'Nabíjení'),
      'above_horizon' => _t(
        'Above horizon',
        'Boven de horizon',
        'Über dem Horizont',
        'Nad obzorem',
      ),
      'below_horizon' => _t(
        'Below horizon',
        'Onder de horizon',
        'Unter dem Horizont',
        'Pod obzorem',
      ),
      _ => null,
    };
    if (hit != null) return hit;
    return raw.isEmpty
        ? raw
        : raw[0].toUpperCase() + raw.substring(1).replaceAll('_', ' ');
  }

  // ---- dates ---------------------------------------------------------------

  /// Monday = 0, as `DateTime.weekday - 1`.
  List<String> get daysShort => switch (lang) {
    Lang.en => const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
    Lang.nl => const ['ma', 'di', 'wo', 'do', 'vr', 'za', 'zo'],
    Lang.de => const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'],
    Lang.cs => const ['po', 'út', 'st', 'čt', 'pá', 'so', 'ne'],
  };
  List<String> get daysLong => switch (lang) {
    Lang.en => const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'],
    Lang.nl => const ['maandag', 'dinsdag', 'woensdag', 'donderdag', 'vrijdag', 'zaterdag', 'zondag'],
    Lang.de => const ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'],
    Lang.cs => const ['pondělí', 'úterý', 'středa', 'čtvrtek', 'pátek', 'sobota', 'neděle'],
  };
  List<String> get months => switch (lang) {
    Lang.en => const [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ],
    Lang.nl => const [
      'januari', 'februari', 'maart', 'april', 'mei', 'juni',
      'juli', 'augustus', 'september', 'oktober', 'november', 'december',
    ],
    Lang.de => const [
      'Januar', 'Februar', 'März', 'April', 'Mai', 'Juni',
      'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember',
    ],
    // the genitive, as a date says it: 16. listopadu
    Lang.cs => const [
      'ledna', 'února', 'března', 'dubna', 'května', 'června',
      'července', 'srpna', 'září', 'října', 'listopadu', 'prosince',
    ],
  };

  String dayShort(DateTime d) => daysShort[d.weekday - 1];

  /// The clock's date line: `Monday 13 November`, `maandag 13 november`,
  /// `Montag, 13. November`, `pondělí 13. listopadu`.
  String longDate(DateTime d) {
    final day = daysLong[d.weekday - 1], month = months[d.month - 1];
    return switch (lang) {
      Lang.en || Lang.nl => '$day ${d.day} $month',
      Lang.de => '$day, ${d.day}. $month',
      Lang.cs => '$day ${d.day}. $month',
    };
  }

  // ---- light ---------------------------------------------------------------

  String get lightLow => _t('Low', 'Laag', 'Niedrig', 'Tlumené');
  String get lightMid => _t('Mid', 'Half', 'Mittel', 'Střední');
  String get lightFull => _t('Full', 'Vol', 'Voll', 'Plné');

  // ---- cover ---------------------------------------------------------------

  String get coverOpening => _t('Opening', 'Gaat open', 'Öffnet', 'Otevírá se');
  String get coverClosing => _t('Closing', 'Gaat dicht', 'Schließt', 'Zavírá se');
  String coverPercentOpen(int pct) =>
      _t('$pct% open', '$pct% open', '$pct% offen', '$pct% otevřeno');
  String get coverOpen => _t('Open', 'Openen', 'Öffnen', 'Otevřít');
  String get coverStop => _t('Stop', 'Stop', 'Stopp', 'Zastavit');
  String get coverClose => _t('Close', 'Sluiten', 'Schließen', 'Zavřít');
  String get coverPresetOpen => _t('Open', 'Open', 'Offen', 'Otevřeno');
  String get coverPresetHalf => _t('Half', 'Half', 'Halb', 'Napůl');
  String get coverPresetShut => _t('Shut', 'Dicht', 'Zu', 'Zavřeno');

  // ---- climate -------------------------------------------------------------

  String? hvacMode(String mode) => switch (mode) {
    'off' => off,
    'heat' => _t('Heat', 'Verwarmen', 'Heizen', 'Topení'),
    'cool' => _t('Cool', 'Koelen', 'Kühlen', 'Chlazení'),
    'heat_cool' || 'auto' => _t('Auto', 'Auto', 'Auto', 'Auto'),
    'dry' => _t('Dry', 'Drogen', 'Trocknen', 'Odvlhčování'),
    'fan_only' => _t('Fan', 'Ventilator', 'Lüfter', 'Ventilátor'),
    _ => null,
  };

  /// What the thermostat is doing right now (`hvac_action`).
  String hvacAction(String action) => switch (action) {
    'heating' => _t('Heating', 'Verwarmt', 'Heizt', 'Topí'),
    'cooling' => _t('Cooling', 'Koelt', 'Kühlt', 'Chladí'),
    'drying' => _t('Drying', 'Droogt', 'Trocknet', 'Odvlhčuje'),
    'fan' => _t('Fan', 'Ventileert', 'Lüftet', 'Větrá'),
    'idle' => _t('Idle', 'Inactief', 'Leerlauf', 'Nečinné'),
    'off' => off,
    'preheating' => _t('Preheating', 'Voorverwarmen', 'Vorheizen', 'Předehřívá'),
    'defrosting' => _t('Defrosting', 'Ontdooien', 'Abtauen', 'Odmrazuje'),
    _ => state(action),
  };
  String climateNow(String temp) => _t('Now $temp°', 'Nu $temp°', 'Jetzt $temp°', 'Nyní $temp°');
  String get climateEco => _t('Eco', 'Eco', 'Eco', 'Eco');
  String get climateDay => _t('Day', 'Dag', 'Tag', 'Den');
  String get climateWarm => _t('Warm', 'Warm', 'Warm', 'Teplo');

  // ---- media ---------------------------------------------------------------

  String get mediaNothing => _t(
    'Nothing playing',
    'Er speelt niets',
    'Keine Wiedergabe',
    'Nic nehraje',
  );
  String get mediaPaused => _t('Paused', 'Gepauzeerd', 'Pausiert', 'Pozastaveno');
  String get mediaPlaying => _t('Playing', 'Speelt af', 'Wiedergabe', 'Přehrává se');
  String get mediaPrevious => _t('Previous', 'Vorige', 'Zurück', 'Předchozí');
  String get mediaPause => _t('Pause', 'Pauze', 'Pause', 'Pozastavit');
  String get mediaPlay => _t('Play', 'Afspelen', 'Abspielen', 'Přehrát');
  String get mediaNext => _t('Next', 'Volgende', 'Weiter', 'Další');
  String get mediaStop => _t('Stop', 'Stop', 'Stopp', 'Zastavit');

  // ---- status --------------------------------------------------------------

  String get detected => _t('Detected', 'Gedetecteerd', 'Erkannt', 'Zjištěno');
  String get clear => _t('Clear', 'Vrij', 'Frei', 'Klid');
  String get wet => _t('Wet', 'Nat', 'Nass', 'Mokro');
  String get dry => _t('Dry', 'Droog', 'Trocken', 'Sucho');
  String get problem => _t('Problem', 'Probleem', 'Problem', 'Problém');
  String get ok => _t('OK', 'OK', 'OK', 'OK');
  String get allClear => _t('All clear', 'Alles in orde', 'Alles in Ordnung', 'Vše v pořádku');

  // ---- calendar ------------------------------------------------------------

  String get calToday => _t('Today', 'Vandaag', 'Heute', 'Dnes');
  String get calTomorrow => _t('Tomorrow', 'Morgen', 'Morgen', 'Zítra');
  String get calAllDay => _t('All day', 'Hele dag', 'Ganztägig', 'Celý den');
  String calUntil(String time) => _t('until $time', 'tot $time', 'bis $time', 'do $time');
  String get calNothing => _t('Nothing coming up', 'Niets gepland', 'Keine Termine', 'Nic v plánu');

  /// A day in the calendar card's date column: `Wed 10 Dec`, `wo 10 dec`,
  /// `Mi, 10. Dez`, `st 10. 12.` - the same words as the web card. Czech dates
  /// are short in numbers: cut to three letters, June and July are the same.
  String shortDate(DateTime d) {
    final month = months[d.month - 1].substring(0, 3);
    return switch (lang) {
      Lang.en || Lang.nl => '${dayShort(d)} ${d.day} $month',
      Lang.de => '${dayShort(d)}, ${d.day}. $month',
      Lang.cs => '${dayShort(d)} ${d.day}. ${d.month}.',
    };
  }

  // ---- buttons, camera -----------------------------------------------------

  String get tapAgain => _t('Tap again', 'Tik nogmaals', 'Erneut tippen', 'Klepněte znovu');
  String get run => _t('Run', 'Uitvoeren', 'Ausführen', 'Spustit');
  String get cameraUnavailable =>
      _t(
        'Camera unavailable',
        'Camera niet beschikbaar',
        'Kamera nicht verfügbar',
        'Kamera nedostupná',
      );
  String get noPicture => _t('No picture', 'Geen beeld', 'Kein Bild', 'Bez obrazu');

  // ---- alarm ---------------------------------------------------------------

  String alarmMode(String key) => switch (key) {
    'home' => _t('Home', 'Thuis', 'Zuhause', 'Doma'),
    'away' => _t('Away', 'Afwezig', 'Abwesend', 'Pryč'),
    'night' => _t('Night', 'Nacht', 'Nacht', 'Noc'),
    'custom_bypass' => _t('Bypass', 'Overbruggen', 'Überbrücken', 'Obejití'),
    'vacation' => _t('Vacation', 'Vakantie', 'Urlaub', 'Dovolená'),
    _ => state(key),
  };

  /// The keypad title for arming in a mode: `Arm away`, `Afwezig
  /// inschakelen`, `Abwesend aktivieren`, `Zabezpečit: pryč`.
  String armIn(String key) {
    final m = alarmMode(key);
    return _t(
      'Arm ${m.toLowerCase()}',
      '$m inschakelen',
      '$m aktivieren',
      'Zabezpečit: ${m.toLowerCase()}',
    );
  }

  String get disarm => _t('Disarm', 'Uitschakelen', 'Deaktivieren', 'Odbezpečit');
  String get disarmed => _t('Disarmed', 'Uitgeschakeld', 'Deaktiviert', 'Odbezpečeno');
  String get armedHome => _t(
    'Armed home',
    'Ingeschakeld thuis',
    'Aktiviert zuhause',
    'Zabezpečeno (doma)',
  );
  String get armedAway => _t(
    'Armed away',
    'Ingeschakeld afwezig',
    'Aktiviert abwesend',
    'Zabezpečeno (pryč)',
  );
  String get armedNight => _t(
    'Armed night',
    'Ingeschakeld nacht',
    'Aktiviert Nacht',
    'Zabezpečeno (noc)',
  );
  String get armedVacation =>
      _t('Armed vacation', 'Ingeschakeld vakantie', 'Aktiviert Urlaub', 'Zabezpečeno (dovolená)');
  String get armedBypass =>
      _t(
        'Armed (bypass)',
        'Ingeschakeld (overbrugd)',
        'Aktiviert (überbrückt)',
        'Zabezpečeno (obejití)',
      );
  String get arming => _t('Arming…', 'Inschakelen…', 'Aktiviere…', 'Zabezpečování…');
  String get disarming => _t('Disarming…', 'Uitschakelen…', 'Deaktiviere…', 'Odbezpečování…');
  String get pending => _t('Pending…', 'In afwachting…', 'Ausstehend…', 'Čeká se…');
  String get triggered => _t('TRIGGERED', 'ALARM', 'ALARM', 'POPLACH');
  String changedBy(String who) => _t('by $who', 'door $who', 'von $who', 'změna: $who');
  String get enterCode => _t('Enter the code', 'Voer de code in', 'Code eingeben', 'Zadejte kód');
  String get wrongCode => _t('Wrong code', 'Verkeerde code', 'Falscher Code', 'Nesprávný kód');

  // ---- weather -------------------------------------------------------------

  /// HA's condition ids in a sentence. Anything not listed reads fine with
  /// its dashes turned into spaces.
  String condition(String id) => switch (id) {
    'clear-night' => _t('Clear', 'Helder', 'Klar', 'Jasno'),
    'cloudy' => _t('Cloudy', 'Bewolkt', 'Bewölkt', 'Zataženo'),
    'exceptional' => _t('Severe', 'Extreem weer', 'Unwetter', 'Extrémní počasí'),
    'fog' => _t('Fog', 'Mist', 'Nebel', 'Mlha'),
    'hail' => _t('Hail', 'Hagel', 'Hagel', 'Kroupy'),
    'lightning' => _t('Lightning', 'Onweer', 'Gewitter', 'Bouřka'),
    'lightning-rainy' => _t('Thunder, rain', 'Onweer, regen', 'Gewitter, Regen', 'Bouřka, déšť'),
    'partlycloudy' => _t('Partly cloudy', 'Half bewolkt', 'Teilweise bewölkt', 'Polojasno'),
    'pouring' => _t('Heavy rain', 'Stortregen', 'Starkregen', 'Silný déšť'),
    'rainy' => _t('Rainy', 'Regen', 'Regen', 'Déšť'),
    'snowy' => _t('Snowy', 'Sneeuw', 'Schnee', 'Sníh'),
    'snowy-rainy' => _t('Sleet', 'Natte sneeuw', 'Schneeregen', 'Déšť se sněhem'),
    'sunny' => _t('Sunny', 'Zonnig', 'Sonnig', 'Slunečno'),
    'windy' || 'windy-variant' => _t('Windy', 'Winderig', 'Windig', 'Větrno'),
    _ => state(id.replaceAll('-', ' ')),
  };
  String get night => _t('Night', 'Nacht', 'Nacht', 'Noc');
  String get wind => _t('Wind', 'Wind', 'Wind', 'Vítr');

  /// The screensaver's rain line: `80% · 1.2mm rain`.
  String rainLine(String rain) => _t('$rain rain', '$rain regen', '$rain Regen', '$rain déšť');

  // ---- dashboard messages --------------------------------------------------

  String get tokenRejected => _t(
    'That token was rejected. Paste a new one.',
    'Dat token is geweigerd. Plak een nieuw token.',
    'Dieser Token wurde abgelehnt. Füge einen neuen ein.',
    'Tento token byl odmítnut. Vložte nový.',
  );
  String noCards(String dashboard) => _t(
    'The dashboard "$dashboard" has no cards this app can draw. It needs custom:nspanel-* cards.',
    'Het dashboard "$dashboard" heeft geen kaarten die deze app kan tekenen. Het heeft custom:nspanel-* kaarten nodig.',
    'Das Dashboard "$dashboard" hat keine Karten, die diese App zeichnen kann. Es braucht custom:nspanel-* Karten.',
    'Dashboard "$dashboard" nemá žádné karty, které tato aplikace umí '
        'vykreslit. Potřebuje karty custom:nspanel-*.',
  );
  String get defaultDashboardShort => _t('default', 'standaard', 'Standard', 'výchozí');
  String get theDefaultDashboard =>
      _t(
        'the default dashboard',
        'het standaarddashboard',
        'das Standard-Dashboard',
        'výchozí dashboard',
      );
  String couldNotLoad(String name, Object e) => _t(
    'Could not load $name: $e',
    'Kon $name niet laden: $e',
    '$name konnte nicht geladen werden: $e',
    'Nepodařilo se načíst $name: $e',
  );
  String notTakenOver(String path) => _t(
    'Dashboard "$path" exists but has no saved config yet - it is still the '
        'auto-generated one. In Home Assistant open it, then ⋮ → Edit dashboard → '
        'Take control, add the nspanel cards and save. This panel reloads on its own.',
    'Dashboard "$path" bestaat, maar heeft nog geen opgeslagen configuratie - het is '
        'nog het automatisch gegenereerde. Open het in Home Assistant, dan ⋮ → Dashboard '
        'bewerken → Overnemen, voeg de nspanel-kaarten toe en sla op. Dit paneel laadt '
        'vanzelf opnieuw.',
    'Das Dashboard "$path" existiert, hat aber noch keine gespeicherte Konfiguration - '
        'es ist noch das automatisch erzeugte. Öffne es in Home Assistant, dann ⋮ → '
        'Dashboard bearbeiten → Kontrolle übernehmen, füge die nspanel-Karten hinzu und '
        'speichere. Dieses Panel lädt von selbst neu.',
    'Dashboard "$path" existuje, ale zatím nemá uloženou konfiguraci - je to '
        'stále ten automaticky vygenerovaný. Otevřete ho v Home Assistantu, pak ⋮ → '
        'Upravit dashboard → Převzít kontrolu, přidejte karty nspanel a uložte. '
        'Tento panel se načte znovu sám.',
  );
  String get emptyForDefault => _t(
    '(empty) for the default dashboard',
    '(leeg) voor het standaarddashboard',
    '(leer) für das Standard-Dashboard',
    '(prázdné) pro výchozí dashboard',
  );
  String get dashboardsHere => _t(
    'Dashboards on this Home Assistant:',
    'Dashboards in deze Home Assistant:',
    'Dashboards in diesem Home Assistant:',
    'Dashboardy v tomto Home Assistantu:',
  );
  String get howToChange => _t(
    'Hold two fingers on the screen to change it.',
    'Houd twee vingers op het scherm om dit te wijzigen.',
    'Halte zwei Finger auf den Bildschirm, um das zu ändern.',
    'Změníte to podržením dvou prstů na obrazovce.',
  );

  // ---- setup screen --------------------------------------------------------

  String get setupTitle =>
      _t(
        'Connect to Home Assistant',
        'Verbinden met Home Assistant',
        'Mit Home Assistant verbinden',
        'Připojení k Home Assistantu',
      );
  String get setupIntro => _t(
    'Create a long-lived access token under your profile, Security, at the '
        'bottom. It is stored on this panel only.',
    'Maak onderaan je profiel, onder Beveiliging, een langlevend toegangstoken aan. '
        'Het wordt alleen op dit paneel bewaard.',
    'Erstelle unten in deinem Profil unter Sicherheit einen langlebigen '
        'Zugangstoken. Er wird nur auf diesem Panel gespeichert.',
    'Dlouhodobý přístupový token vytvoříte ve svém profilu v části Zabezpečení, '
        'úplně dole. Uloží se jen v tomto panelu.',
  );
  String get setupBothNeeded => _t(
    'Both the URL and a token are needed.',
    'Zowel de URL als een token is nodig.',
    'Sowohl die URL als auch ein Token werden benötigt.',
    'Je potřeba zadat URL i token.',
  );
  String get setupUrl => _t(
    'Home Assistant URL',
    'Home Assistant-URL',
    'Home Assistant-URL',
    'URL Home Assistantu',
  );
  String get setupToken =>
      _t(
        'Long-lived access token',
        'Langlevend toegangstoken',
        'Langlebiger Zugangstoken',
        'Dlouhodobý přístupový token',
      );
  String get setupNewToken => _t(
    'New token (leave empty to keep the current one)',
    'Nieuw token (leeg laten om het huidige te houden)',
    'Neuer Token (leer lassen, um den aktuellen zu behalten)',
    'Nový token (prázdné = ponechat stávající)',
  );
  String get setupDashboard => _t(
    'Dashboard (url path, empty = default)',
    'Dashboard (url-pad, leeg = standaard)',
    'Dashboard (URL-Pfad, leer = Standard)',
    'Dashboard (cesta v URL, prázdné = výchozí)',
  );
  String get setupExample => _t('e.g.', 'bijv.', 'z. B.', 'např.');
  String get setupDeviceName => _t(
    'Device name in Home Assistant',
    'Apparaatnaam in Home Assistant',
    'Gerätename in Home Assistant',
    'Název zařízení v Home Assistantu',
  );
  String get setupMqtt => _t(
    'MQTT broker (host or host:port, empty = no device)',
    'MQTT-broker (host of host:poort, leeg = geen apparaat)',
    'MQTT-Broker (Host oder Host:Port, leer = kein Gerät)',
    'MQTT broker (host nebo host:port, prázdné = bez zařízení)',
  );
  String get setupMqttUser => _t('MQTT user', 'MQTT-gebruiker', 'MQTT-Benutzer', 'Uživatel MQTT');
  String get setupMqttPass => _t('MQTT password', 'MQTT-wachtwoord', 'MQTT-Passwort', 'Heslo MQTT');
  String get setupPassKept =>
      _t('password (kept)', 'wachtwoord (bewaard)', 'Passwort (beibehalten)', 'heslo (ponecháno)');
  String setupTextSize(int min, int max) => _t(
    'Text size in % ($min-$max)',
    'Tekstgrootte in % ($min-$max)',
    'Textgröße in % ($min-$max)',
    'Velikost textu v % ($min-$max)',
  );
  String get setupConnect => _t('Connect', 'Verbinden', 'Verbinden', 'Připojit');
  String get setupNoProximity => _t(
    'No proximity sensor on this device.',
    'Geen nabijheidssensor op dit apparaat.',
    'Kein Näherungssensor auf diesem Gerät.',
    'Toto zařízení nemá senzor přiblížení.',
  );
  String setupProximityNow(String v) => _t(
    'Proximity sensor now: $v',
    'Nabijheidssensor nu: $v',
    'Näherungssensor jetzt: $v',
    'Senzor přiblížení nyní: $v',
  );
  String get setupApp => _t('App', 'App', 'App', 'Aplikace');
  String setupUpdateTo(String v) => _t(
    'Update to $v',
    'Bijwerken naar $v',
    'Auf $v aktualisieren',
    'Aktualizovat na $v',
  );
  String get setupCheckUpdates =>
      _t(
        'Check for updates',
        'Zoeken naar updates',
        'Nach Updates suchen',
        'Zkontrolovat aktualizace',
      );

  // ---- voice ---------------------------------------------------------------

  String get voiceListening => _t('Listening', 'Luisteren', 'Zuhören', 'Poslouchám');
  String get voiceListeningHint =>
      _t('I am all ears…', 'Ik luister…', 'Ich höre zu…', 'Jsem jedno ucho…');
  String get voiceThinking => _t('Thinking', 'Denken', 'Denken', 'Přemýšlím');
  String get voiceThinkingHint =>
      _t('Working on it…', 'Even nadenken…', 'Einen Moment…', 'Pracuji na tom…');
  String get voiceResponding => _t('Responding', 'Antwoorden', 'Antworten', 'Odpovídám');
  String get voiceRespondingHint => _t('Speaking…', 'Aan het woord…', 'Spricht…', 'Mluvím…');
  String get voiceDone => _t('Done', 'Klaar', 'Fertig', 'Hotovo');
  String get voiceDoneHint =>
      _t('Tap to close', 'Tik om te sluiten', 'Zum Schließen tippen', 'Klepnutím zavřete');
  String get voiceFailed => _t(
    'That did not work',
    'Dat lukte niet',
    'Das hat nicht geklappt',
    'To se nepovedlo',
  );
  String get voiceFailedHint =>
      _t('Try again', 'Probeer het opnieuw', 'Versuch es noch einmal', 'Zkuste to znovu');
  String get voiceClose => _t('Close', 'Sluiten', 'Schließen', 'Zavřít');
}

/// The panel's language, for every widget under it. Sits above the navigator
/// and the screensaver overlay, so sheets and the saver clock follow too.
class L extends InheritedNotifier<ValueNotifier<Strings>> {
  const L({super.key, required ValueNotifier<Strings> strings, required super.child})
    : super(notifier: strings);

  /// The strings, and a rebuild of the caller when the language changes.
  static Strings of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<L>()?.notifier?.value ??
      Strings.en;
}
