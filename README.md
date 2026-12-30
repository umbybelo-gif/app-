# Ciak — clienti, riprese e consegna del materiale

App iOS **nativa** per chi crea contenuti: gira, organizza per cliente, tiene traccia dei
pagamenti e manda il materiale a chi monta.

Struttura: **Cliente → Giornata → Clip → Riprese (ciak)**.

I video restano sul telefono finché non sei tu a inviarli su Google Drive.

---

## Perché nativa e non una web app

Una web app (PWA) in Safari non può fare quasi nulla di ciò che ti serve:

| Cosa ti serve | Web app | App nativa (questa) |
|---|---|---|
| 4K a 30/60 fps | ❌ risoluzione decisa da Safari | ✅ formato del sensore scelto a mano |
| Stabilizzazione cinematica | ❌ non esposta | ✅ la più forte supportata dal telefono |
| ProRes / HDR 10 bit / Apple Log | ❌ | ✅ dove l'iPhone lo permette |
| Fuoco, ISO, otturatore, bianco manuali | ❌ | ✅ |
| Face ID | ❌ (solo passkey, altra cosa) | ✅ |
| File video pesanti in locale | ❌ quota di Safari, cancellabile dal sistema | ✅ sandbox dell'app |

Per questo il progetto è un'app SwiftUI + AVFoundation.

---

## Requisiti

- Un **Mac** con **Xcode 16 o successivo** (serve solo per installare l'app; poi il Mac non serve più).
- Un **iPhone con iOS 17 o successivo**, collegato via cavo la prima volta.
- Un **Apple ID** qualunque. Non serve l'abbonamento da 99 €/anno.

---

## Installazione sul tuo iPhone

Serve il Mac solo per installarla. Dopo, l'app vive sul telefono da sola.

### 1. Prepara l'iPhone

- Collegalo al Mac con il cavo e **sbloccalo**. Se appare *"Vuoi autorizzare questo computer?"*
  tocca **Autorizza** e inserisci il codice.
- Attiva la **Modalità sviluppatore**: **Impostazioni › Privacy e sicurezza › Modalità sviluppatore**
  → attivala → l'iPhone chiede di **riavviarsi** → dopo il riavvio conferma.
  Da iOS 16 questo passaggio è obbligatorio: senza, Xcode si rifiuta di installare.
  La voce compare solo dopo che l'iPhone è stato collegato almeno una volta a Xcode,
  quindi se non la vedi collega il cavo e riprova.

### 2. Firma l'app col tuo Apple ID

1. Apri **`Ciak.xcodeproj`**.
2. Nella colonna di sinistra clicca il progetto **Ciak** (icona blu in cima),
   poi sotto **TARGETS** seleziona **Ciak** → scheda **Signing & Capabilities**.
3. Spunta **Automatically manage signing**.
4. In **Team** scegli il tuo Apple ID. Se non c'è: `Add an Account…` → accedi → torna indietro
   e selezionalo. Un Apple ID normale basta, non serve pagare.
5. Cambia il **Bundle Identifier** in qualcosa di unico tuo, ad esempio `com.tuonome.ciak`.
   Con un Apple ID gratuito è obbligatorio: `com.ciak.local` è probabilmente già preso da altri.

Quando sotto compare *"Signing Certificate: Apple Development: tua@email"* senza triangoli
gialli, sei a posto.

### 3. Installa

1. In alto, al posto del simulatore, seleziona il **tuo iPhone** dal menu dei dispositivi.
2. Premi **▶︎ (Run)**. La prima volta ci mette un paio di minuti.
3. L'app si installa e **parte da sola**. Xcode potrebbe fermarsi su un errore
   *"Could not launch"*: è normale al primo colpo, basta aprire l'app dalla schermata Home.

### 4. Autorizza lo sviluppatore

Al primo avvio l'iPhone dirà *"Sviluppatore non attendibile"*. Vai su
**Impostazioni › Generali › VPN e gestione dispositivo** → tocca il tuo Apple ID sotto
*App sviluppatore* → **Autorizza**. Poi riapri l'app.

Da qui in poi l'app ti chiederà i permessi per fotocamera, microfono e Face ID: dai tutti sì,
altrimenti non può registrare.

### Aggiornare l'app senza rifare la firma

Le impostazioni di firma (Team e Bundle Identifier) vivono dentro **`Ciak.xcodeproj`**:
si fanno una volta sola, non a ogni Run. Ma se sostituisci l'intera cartella con una
versione nuova, butti via anche quel file e devi rifarle.

Per evitarlo, quando arriva una versione aggiornata **sostituisci solo la cartella `Ciak`**
(quella con il codice) e **tieni il tuo `Ciak.xcodeproj`**. Il progetto raccoglie da solo
tutti i file che trova dentro `Ciak`, quindi file aggiunti o rimossi vengono presi al volo
e la tua firma resta intatta.

L'unica eccezione sono le modifiche alle impostazioni di build (permessi, tema forzato,
versione minima di iOS): lì serve anche il progetto nuovo, e va segnalato di volta in volta.

### Senza cavo, le volte successive

In Xcode: **Window › Devices and Simulators** → seleziona l'iPhone → spunta
**Connect via network**. Da quel momento, finché sono sulla stessa rete Wi-Fi,
puoi reinstallare senza collegare nulla.

### Quanto dura

- **Apple ID gratuito**: l'app smette di aprirsi dopo **7 giorni**. Per rinnovarla ricollega
  l'iPhone e premi di nuovo **Run** — *i video e i progetti restano al loro posto*.
  Limite di 3 app installate così contemporaneamente.
- **Apple Developer Program (99 €/anno)**: l'app dura **1 anno** e non devi ricollegare nulla.
  Se la usi per lavoro, conviene.

### Se si blocca

| Cosa dice Xcode o l'iPhone | Cosa fare |
|---|---|
| *Signing for "Ciak" requires a development team* | Punto 2.4: scegli il Team. |
| *Failed to register bundle identifier* | Punto 2.5: il Bundle Identifier è già usato, cambialo. |
| *Developer Mode disabled* | Punto 1: attiva la Modalità sviluppatore e riavvia. |
| *Untrusted Developer* / *Sviluppatore non attendibile* | Punto 4: autorizza il profilo. |
| *Maximum number of apps for free development profiles* | Con Apple ID gratuito puoi tenerne 3: disinstalla una vecchia app di prova. |
| L'iPhone non compare nel menu dei dispositivi | Sbloccalo, autorizza il computer, prova un'altra porta o un altro cavo (alcuni cavi sono solo di ricarica). |

---

## Provarla subito nel Simulatore (senza iPhone)

Apri `Ciak.xcodeproj`, scegli un simulatore (per esempio *iPhone 17 Pro*) nella barra in alto
e premi **▶︎ Run**. Non serve firmare nulla né collegare niente.

**Cosa funziona nel Simulatore**

- Password dell'app, blocco automatico, schermo oscurato.
- **Face ID simulato**: menu **Features › Face ID › Enrolled**, poi allo sblocco
  **Features › Face ID › Matching Face** (per provare il rifiuto, *Non-matching Face*).
- Clienti, giornate, clip, riprese, pagamenti, note, copione, stella "buona", spostamenti, ricerca.
- Miniature, riproduzione, esportazione `.zip`, salvataggio in Foto, condivisione.

**Cosa NON funziona nel Simulatore**

- **La ripresa.** Il Simulatore non ha hardware fotocamera: AVFoundation non trova
  nessun dispositivo. L'app te lo dice esplicitamente invece di mostrare uno schermo nero.
  Stabilizzazione, 4K, ProRes, HDR e controlli manuali si possono provare **solo su un iPhone vero**.

**Come riempirla comunque di video**

Nella schermata "Fotocamera non disponibile", e nel menu ⋯ di ogni clip, trovi
**Importa da Foto** e **Importa da File**: aggiungono al ciak un video che hai già,
copiandolo nell'archivio dell'app esattamente come una registrazione.
Nel dettaglio della clip il campo *Origine* distingue "Girato con Ciak" da "Importato".

Per avere qualche video nel Simulatore basta **trascinare un file `.mov` o `.mp4`
sulla finestra del Simulatore**: finisce nell'app Foto e da lì lo importi.

---

## Collegare Google Drive

Si fa una volta sola ed è gratis. Google può spostare qualche voce, ma i passaggi sono questi.

1. Apri <https://console.cloud.google.com> e crea un progetto, per esempio "Ciak".
2. **API e servizi › Libreria** → cerca **Google Drive API** → **Abilita**.
3. **Google Auth Platform** (o "Schermata consenso OAuth") → inserisci nome dell'app ed email,
   tipo di pubblico **Esterno**.
4. In **Pubblico** premi **Pubblica app**. Se resta in "Test", Google ti scollega ogni 7 giorni.
5. **Client › Crea client** → tipo **iOS** → ID pacchetto **`com.sector95.ciak`** → **Crea**.
6. Copia l'**ID client** (finisce con `.apps.googleusercontent.com`).
7. Sul telefono: **Ciak › ingranaggio › Invio al montaggio** → incollalo → **Collega Google Drive**.

Ciak può vedere solo i file che crea lei, non il resto del tuo Drive.

**Per il team:** dopo il primo invio, da Google Drive condividi la cartella **Ciak** con chi monta.
Tutto ciò che arriva dopo è già condiviso.

**Sul computer:** installa **Google Drive per desktop** con lo stesso account. La cartella Ciak compare
nel Finder (o in Esplora file) e i video si trascinano direttamente nel programma di montaggio.

## Collegare Telegram

1. Su Telegram scrivi a **@BotFather**, comando `/newbot`, e copia il token.
2. Scrivi un messaggio al tuo nuovo bot, oppure aggiungilo al gruppo di chi monta.
3. In **Ciak › ingranaggio › Invio al montaggio** incolla il token, premi **Trova la chat**, scegli la
   chat e fai un messaggio di prova.

Usa un bot dedicato, non quello del tuo agente AI. I bot di solito non leggono i messaggi di altri bot:
per far arrivare il materiale a un agente usa **Inoltra**, oppure fagli controllare la cartella Drive.

---

## Cosa fa

### Icona

Disegnata a codice: `python3 Tools/make_icon.py`. Colori e inclinazione sono in cima al file.

### Aspetto

Riprende il foglio di camera del set: fondo lavagna, righe sottili, titoli stretti da locandina, etichette
come pezzi di nastro. Il colore ha sempre un significato: ogni cliente ha il suo, il **giallo** sono soldi da
incassare e riprese buone, il **rosso** è registrazione o pagamento scaduto. Le regole sono in
`Ciak/Common/Theme.swift`. L'interfaccia è sempre scura.

### Agenda
La prima pagina riunisce tutto: calendario a settimana o mese, appuntamenti, giornate di riprese, uscite dei
contenuti, ciò che aspetta te e la lista delle cose da fare. Ogni tipo di impegno ha il suo colore; se è solo
contornato è da confermare. Il telefono avvisa
prima degli appuntamenti, alle uscite e alle 9 per le cose da fare con una data.

**Quando sono libero?** propone il primo orario disponibile e i successivi, in base ai tuoi orari di lavoro
(ingranaggio › Orari di lavoro), agli impegni e al margine per spostarti.

**Calendario dell'iPhone** (ingranaggio › Calendario dell'iPhone): Ciak legge gli impegni dei calendari che scegli,
li mostra in agenda e li conta come occupati. Non li modifica, non li salva nell'archivio e non li invia. Serve il
progetto Xcode aggiornato, perché contiene la richiesta di permesso. Se vuoi, scrive appuntamenti e riprese in un calendario separato chiamato
"Ciak". Puoi modificarli da entrambe le parti: se non coincidono vale il Calendario. Eliminare lì una giornata di
riprese la toglie dall'agenda, ma non cancella i video.

### Messaggi ai clienti
Promemoria di un impegno, richiesta di conferma, promemoria di pagamento e proposta di date: Ciak prepara il testo, si
può ritoccare e si apre WhatsApp già compilato. L'invio è sempre manuale. Si parte dall'impegno, dalla giornata di
riprese, dall'avviso del giorno prima o dal link dell'evento nel Calendario. I testi predefiniti si cambiano da
ingranaggio › Messaggi ai clienti. Il promemoria di pagamento si trova solo nell'area riservata.

### Copione sullo schermo
Ogni clip ha il suo copione: scrivilo, incollalo o importalo (testo, RTF, PDF). Nella fotocamera compare in alto,
vicino all'obiettivo, una battuta per riga o in scorrimento automatico, con grandezza, trasparenza e velocità
regolabili. Lo vede solo chi registra: nel video non c'è. Il testo lascia passare i
tocchi: toccandolo si mette a fuoco ciò che c'è dietro.

### Comandi manuali
La fotocamera combinata di iOS non accetta fuoco, esposizione e bianco scelti a mano. Attivandone uno, Ciak passa alla
lente che sta già inquadrando e torna alla combinata quando è di nuovo tutto in automatico. Vanno attivati prima di
registrare, perché cambiare lente interromperebbe il video.

### Clienti e organizzazione
- **Clienti** con foto, referente, settore, telefono, email, indirizzo, Instagram, TikTok, sito e note
  private. Da lì chiami, scrivi su WhatsApp o apri il profilo Instagram.
- **Giornate** con data, note, archiviazione. Quelle nate prima dei clienti sono in "Giornate da assegnare":
  tieni premuto per assegnarle.
- **Clip** con copione e istruzioni per chi monta, e stato: da girare, girata, inviata, in montaggio,
  consegnata, pubblicata. "Lista clip da girare" ne crea tante in una volta, una per riga.
- **Riprese** numerate da sole, con nota e stella "buona".

### Pagamenti
Stanno nell'**Area riservata**, che si apre solo con Face ID o password, anche ad app già aperta: dal menu ⋯
di un cliente vedi se ha pagato, dalle impostazioni il quadro di tutti. Nel resto dell'app i soldi non compaiono.

Per ogni pacchetto: cosa comprende, importo, scadenza e pagamenti ricevuti, con data e metodo. L'app calcola
da sola acconto, saldo e scaduto. Il quadro generale mostra scaduti, prossime scadenze e incassi degli ultimi mesi.
Da un pacchetto puoi preparare un promemoria WhatsApp o ripeterlo il mese dopo. Nessuna fattura.

### Calendario e portale clienti
Ogni clip ha data, piattaforma, testo del post e video montato. Li ritrovi nell'agenda. Con "Visibile al cliente" la clip compare nel suo portale web privato, dove può approvare o
chiedere modifiche. Come attivarlo: `Portale/LEGGIMI.md`.

### Invio al montaggio
Il tasto con l'aeroplanino carica le riprese (tutte o solo le buone) su Google Drive in
`Ciak/Cliente/Giornata/Clip`, con un file `ISTRUZIONI.txt`, e manda l'avviso con il link su Telegram.
Contatti, note del cliente e pagamenti non finiscono mai in quella cartella.

- **Tieni aperta l'app** fino alla fine. Se la rete cade, il caricamento riprende da dove era arrivato.
- **Inoltra** condivide il messaggio con il link dove vuoi, a nome tuo.
- **Libera spazio** toglie dal telefono solo le riprese di cui su Drive c'è una copia identica;
  si riscaricano aprendole.
- Dopo ogni invio, clienti, giornate e pagamenti vengono copiati in **"Ciak - Backup privato"**.
  Contiene i pagamenti: **non condividere quella cartella**.

### Ripresa
- Sceglie da solo il **formato migliore del sensore** che soddisfa le tue impostazioni
  (non usa i preset generici, quindi 4K60 e HDR arrivano davvero).
- **Stabilizzazione**: prova nell'ordine cinematica potenziata → cinematica estesa → cinematica →
  standard, e ti mostra sempre **quale è stata applicata davvero**.
- **Codec**: HEVC, H.264, ProRes (dove supportato).
- **Colore**: SDR, HDR 10 bit (HLG), Apple Log (iPhone 15 Pro e successivi).
- **Audio**: stereo e riduzione del rumore del vento dove il sistema li offre.
- **Controlli manuali**: fuoco, compensazione EV, ISO + otturatore, temperatura colore.
- Zoom continuo con le fermate reali degli obiettivi (0.5× / 1× / 2× / 3× / 5×), tocca per mettere
  a fuoco, torcia, griglia dei terzi, orizzonte gestito da `RotationCoordinator`.
- Controlla lo spazio libero prima di far partire una registrazione.

### Esportazione
- **Condividi** una clip singola (AirDrop, File, Mail, WhatsApp…).
- **Salva in Foto** una o più clip.
- **Importa** video già esistenti da Foto o da File, direttamente dentro una clip.
- **Esporta un intera giornata o clip in .zip**, con i file rinominati in modo leggibile
  (`Clip_Ciak-03_BUONA.mov`), le cartelle divise per clip e un `NOTE.txt` con durate,
  dati tecnici e le tue annotazioni.
- **Cavo**: l'app espone i suoi file, quindi puoi prenderli da **Finder › iPhone › File › Ciak**
  senza passare da nessuna app.

### Sicurezza
- Password dell'app obbligatoria al primo avvio.
- Sblocco con **Face ID / Touch ID** (attivabile e disattivabile).
- Blocco automatico configurabile (subito / 1 / 5 / 15 minuti).
- Dopo lo sblocco si riprende da dove si era, con i moduli ancora compilati. La scheda cliente e il copione si
  recuperano anche se iOS ha chiuso l'app nel frattempo.
- Schermo oscurato nel selettore app, così le anteprime non mostrano i tuoi video.
- La password **non viene salvata**: nel portachiavi finisce solo un hash PBKDF2-SHA256
  (210.000 iterazioni, sale casuale), con accessibilità limitata a questo dispositivo.

> ⚠️ Se dimentichi la password, l'unico modo di rientrare è disinstallare l'app, e questo **cancella
> i video dal telefono**. Restano quelli già inviati su Drive.

---

## Struttura del codice

```
Ciak/
  CiakApp.swift            avvio e instradamento blocco/sblocco
  Auth/                    password (PBKDF2 + Keychain), Face ID, schermate di blocco
  Model/                   Client, Project (giornata), Sketch (clip), Clip (ripresa) e l'archivio su disco (JSON + file)
  Camera/                  sessione AVFoundation, impostazioni, controlli manuali, UI di ripresa
  Delivery/                Google Drive, Telegram, copia dell'archivio
  Portal/                  portale clienti e calendario
  Home/                    agenda, cose da fare, avvisi
  Library/                 clienti, giornate, clip, dettaglio clip, impostazioni
  Export/                  condivisione, salvataggio in Foto, archivio .zip
  Common/                  miniature e componenti riutilizzabili
```

I dati stanno in `Documents/library.json` (con `library.backup.json` come copia precedente), i video in `Documents/Media/`,
le miniature in `Documents/Thumbs/`.

---

## Limiti da conoscere

Sono limiti di iOS, non del codice: nessuna app di terze parti può superarli.

- **Modalità Azione** e **Modalità Cinema** sono esclusive dell'app Fotocamera di Apple:
  AVFoundation non le espone. La stabilizzazione "cinematica potenziata" è l'equivalente
  più vicino disponibile.
- Alcune combinazioni si escludono a vicenda (per esempio ProRes a 4K60, o stabilizzazione
  massima ad alti frame rate). L'app non finge: sceglie il formato più vicino possibile,
  corregge le impostazioni e ti mostra quello che sta davvero usando.
- Il bitrate di HEVC/H.264 lo decide il sistema. Se vuoi il controllo totale sulla qualità,
  usa ProRes.
- iOS interrompe la registrazione se l'app va in background: è il comportamento previsto
  per tutte le app fotocamera.

---

## Se qualcosa non compila

- **"Signing for Ciak requires a development team"** → punto 3 dell'installazione.
- **"Failed to register bundle identifier"** → il Bundle Identifier è già usato da qualcun altro:
  cambialo (punto 4).
- Errori su `multichannelAudioMode` o `isWindNoiseRemoval…`: serve Xcode 16 o successivo.