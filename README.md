# Hoshi

App iOS per guardare anime, film e serie TV tramite moduli esterni (SwiftUI).

## Stato attuale

Questa è la base dell'app: tre schermate raggiungibili da una tab bar
inferiore in stile scuro (come Eclipse), senza ancora alcun modulo di
contenuto collegato.

- **Scopri** — schermata di ricerca (placeholder, in attesa dei moduli esterni)
- **Anime** — libreria degli anime salvati
- **Film e Serie TV** — libreria di film e serie TV salvati

Il sistema di moduli esterni (sorgenti di contenuto installabili, come nei
progetti Eclipse/Shirox/Luna) non è ancora implementato: è il prossimo passo
naturale una volta validata la base dell'app.

## Struttura del progetto

```
Hoshi.xcodeproj/     Progetto Xcode
Hoshi/               Codice sorgente SwiftUI
  HoshiApp.swift      Entry point dell'app
  ContentView.swift   Tab bar principale (Scopri / Anime / Film e Serie TV)
  Theme/              Aspetto della tab bar e colori base
  Views/              Le tre schermate principali
ipabuild.sh          Script di build locale/CI per generare l'.ipa
.github/workflows/   Pipeline GitHub Actions per la build automatica
```

## Build dell'IPA su GitHub

Non serve un Mac: la build gira su GitHub Actions (runner macOS).

1. Fai push del repository su GitHub.
2. Vai su **Actions → Build iOS IPA → Run workflow** (oppure aspetta che
   parta da solo con un push su `main`).
3. A fine build, scarica l'artifact `Hoshi-iOS-unsigned-<numero>` dalla pagina
   della run: contiene `Hoshi.ipa`.

L'IPA prodotto **non è firmato** (come da prassi per questo tipo di app):
per installarlo su un dispositivo devi ririfirmarlo con uno strumento come
AltStore, SideStore o Sideloadly.

## Build locale (richiede macOS + Xcode)

```bash
./ipabuild.sh
```

L'ipa viene creato in `build/Hoshi.ipa`.
