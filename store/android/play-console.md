# Play Console – Budget

Paket `space.mai.mai_budget_planer` · Repo `mai-budget-planer` · Stand 30.12.2026
(App-Stand: Commit `6836822`, Profile + Familienserver + optionale KI)

> Keine Rechtsberatung. Die Antworten beruhen auf dem Code im Repo (Manifest,
> Gradle, Dart/Kotlin) zum heutigen Stand. Ändert sich die App, prüfe sie neu.
> Die Fragen und Optionen in der Play Console benennt Google gelegentlich um;
> ordne sie sinngemäß zu.

## Was sich gegenüber Oktober geändert hat

- Die App hat jetzt `INTERNET` – ausschließlich für den optionalen,
  selbst gehosteten Familienserver (Mai Hub) unter der Adresse, die der
  Nutzer einträgt. Release nur HTTPS (`network_security_config.xml`, Klartext
  nur für localhost/Emulator). Ohne eingetragenen Server kein Netzverkehr.
- Neu: Profile (gemeinsam mit den anderen Mai-Apps), Ende-zu-Ende-
  verschlüsselter Abgleich, optionale KI über das Gateway des Servers
  (Standard aus).
- Die Uhr-App bleibt ohne `INTERNET` (CI prüft das im Release-APK).
- Darum ändern sich **Datensicherheit** (§ 2) und die **Datenschutzerklärung**.
  Die alte Aussage „keine Internet-Berechtigung“ steht nirgends mehr.

## 1. Datenschutzerklärung (App-Inhalte → Datenschutzerklärung)

- URL: `https://mai-space.github.io/mai-budget-planer/datenschutz/`
  (Englisch: `…/datenschutz/#en`; `…/privacy/` leitet weiter)
- Quelle im Repo: `docs/datenschutz/index.html` (Deutsch + Englisch), hier
  als `datenschutz.de.md` / `privacy.en.md` / `index.html`.

## 2. Data safety (App-Inhalte → Datensicherheit)

Googles Regeln dazu: „Erheben“ heißt, Daten verlassen das Gerät. Ausgenommen
sind Daten, die Ende-zu-Ende-verschlüsselt übertragen werden (für niemanden
außer Sender und Empfänger lesbar), und Daten, die nur kurzzeitig im Speicher
verarbeitet werden („ephemeral“) – Letztere gibst du im Formular an und
markierst sie als ephemer.

Was die App wirklich verschickt (nur mit eingerichtetem Familienserver):

| Was | Wie | Folge fürs Formular |
|---|---|---|
| Budget, Profile, Familienname | Ende-zu-Ende-verschlüsselt | nicht angeben |
| Benutzername (Kürzel), öffentliche Schlüssel, Gerätename „Budget“, Familienmitgliedschaft | im Klartext an den Server (nötig für Anmeldung/Konto) | **angeben** |
| KI-Anfragen: Postenbezeichnung, Anbieter, Bereichsnamen, gerundete Summen | im Klartext an das Gateway, laut Protokoll ohne Speicherung | **angeben, ephemer** |
| Widget-Werte an die eigene Uhr | Wearable Data Layer zwischen den eigenen Geräten | nicht angeben |
| Sicherung `.maibudget` | vom Nutzer ausgelöst, eigene Datei | nicht angeben |

Der Server gehört nicht dir als Entwickler, sondern dem Nutzer bzw. seiner
Familie. Ob Google das trotzdem als „Erheben“ zählt, ist nicht eindeutig
geregelt. Die vorsichtige Antwort unten gibt es an; damit bist du auf der
sicheren Seite.

**Erhebt oder teilt deine App erforderliche Nutzerdatentypen?** → **Ja**

**Werden alle erhobenen Daten bei der Übertragung verschlüsselt?** → **Ja**
(Release erlaubt nur HTTPS)

**Bietet ihr eine Möglichkeit, das Löschen von Daten anzufordern?** → **Ja**
(siehe § 2a)

Datentypen:

| Kategorie → Typ | Erhoben | Geteilt | Ephemer | Pflicht/optional | Zweck |
|---|---|---|---|---|---|
| Persönliche Daten → Nutzer-IDs | Ja | Nein | Nein | Optional | App-Funktionen, Kontoverwaltung |
| Finanzinformationen → Sonstige Finanzinformationen | Ja | Nein | **Ja** | Optional | App-Funktionen |

Nicht angeben: Name, E-Mail, Standort, Kontakte, Fotos, Audio, App-Aktivität,
Diagnosedaten, Geräte-IDs (die App schickt keine Werbe- oder Android-ID).
„Geteilt“ bleibt Nein: Der Nutzer schickt die Daten an seinen eigenen Server,
nicht du an Dritte.

Im Store steht danach etwa: „Diese App kann folgende Datentypen erheben:
Personenbezogene Daten, Finanzinformationen · Daten werden bei der
Übertragung verschlüsselt · Du kannst das Löschen von Daten beantragen.“

### 2a. Konto löschen (Pflichtangabe, weil man in der App ein Konto anlegen kann)

Google verlangt bei Apps, in denen man ein Konto anlegt, eine Löschmöglichkeit
in der App **und** eine Web-Adresse dafür.

- Web-Adresse für das Formular:
  `https://mai-space.github.io/mai-budget-planer/datenschutz/#loeschen`
  (erklärt: Konto und Daten liegen auf dem eigenen Familienserver; der
  Admin löscht sie, „Vom Server trennen“ löscht die Anmeldung auf dem Gerät).
- **Offener Punkt:** In der App gibt es heute nur „Vom Server trennen“, kein
  „Konto löschen“. Das Protokoll kann es schon (`DELETE /v1/account`, app-hub
  `PROTOCOL.md` § 6.3). Vor dem Einreichen einen Eintrag „Konto auf dem Server
  löschen“ auf der Familienserver-Seite ergänzen, sonst kann die Prüfung das
  bemängeln.

### 2b. KI-generierte Inhalte

Googles Richtlinie zu KI-generierten Inhalten verlangt, dass Nutzer anstößige
KI-Antworten **in der App melden** können. Budget zeigt KI-Text im
Monatsrückblick (Tipps). **Offener Punkt:** Dort fehlt eine Meldefunktion
(z. B. „Antwort melden“ per E-Mail an joel@maispace.de, wie für Ärzte
empfohlen). Die Bereichsvorschläge sind unkritisch (nur Auswahl aus den
eigenen Bereichen).

## 3. Gesundheits-Apps

„Meine App hat keine Gesundheitsfunktionen“ wählen.

## 4. Finanzfunktionen (App-Inhalte → Finanzfunktionen)

Unverändert: reiner Planer, keine Bankanbindung, keine Zahlungen, keine
Kredite, kein Handel, keine Kryptowährungen. Option „keine
Finanzdienstleistungen“ bzw. „Budgetplanung / persönliche Finanzverwaltung
ohne Kontozugriff“. Keine Lizenzen nötig.

## 5. Erklärungen zu Berechtigungen

Keine Erklärung nötig: `INTERNET` ist eine normale Berechtigung,
`USE_BIOMETRIC` ebenso. Keine Standort-, Kontakte-, Telefon-, Kamera- oder
Mikrofonrechte (CI prüft im Release-APK, dass Telefon-, Standort- und
Kontakte-Rechte fehlen). Vor dem Upload trotzdem einmal
`aapt2 dump permissions` auf das `.aab`/APK: erwartet sind nur `INTERNET`,
`USE_BIOMETRIC` und von Flutter/AndroidX hinzugefügte normale Rechte, **kein**
`com.google.android.gms.permission.AD_ID`.

## 6. Altersfreigabe (IARC-Fragebogen)

- Kategorie: **Alle anderen App-Typen** (bzw. Produktivität/Finanzen)
- Gewalt, Sexualität, Sprache, Drogen, Glücksspiel, Horror: **Nein**
- Nutzer interagieren oder tauschen Inhalte aus: **Ja** – nur mit
  eingeladenen Familienmitgliedern über den eigenen Familienserver (gemeinsames
  Budget, Profile). Keine öffentlichen Inhalte, kein Chat.
- Teilt den Standort: **Nein** · Digitale Käufe: **Nein**
- Erwartetes Ergebnis: USK 0 / PEGI 3, Hinweis „Nutzer interagieren“

## Weitere App-Inhalte

| Abschnitt | Antwort |
|---|---|
| Werbung | Nein, die App enthält keine Werbung |
| App-Zugriff | Alle Funktionen sind ohne Zugangsdaten nutzbar. Hinweis für die Prüfung: „Der Familienserver (Einstellungen → Familienserver) ist optional und verbindet sich nur mit einem selbst gehosteten Mai Hub (Open Source, github.com/mai-space/app-hub). Ohne Server funktioniert die App vollständig. KI ist nur mit Server verfügbar und standardmäßig aus.“ Wenn Google einen Zugang verlangt: einen Test-Hub mit Einladungs-Link bereitstellen. Die App-Sperre ist optional und nutzt die Geräte-PIN |
| Werbe-ID | Nein (siehe § 5) |
| Nachrichten-App | Nein |
| Behörden-App | Nein |
| COVID-19 | Nein bzw. nicht zutreffend |
| Zielgruppe | 18 und älter empfohlen. „Spricht die App Kinder an?“: Nein |

## Store-Eintrag

Texte, Screenshots und Feature-Grafik liegen im Repo unter `store/android/`
(Anleitung in `store/android/README.md`). Neu ist der Screenshot
`7-family-server.png`.
