# Portale clienti

Un sito privato dove ogni cliente vede il proprio calendario, le anteprime dei video e può approvare
o chiedere modifiche. L'app Ciak pubblica, il cliente guarda e risponde.

- `database.sql` — tabelle e permessi, da eseguire una volta su Supabase
- `sito/` — il sito da caricare online
- `test/` — le prove dei permessi, da rieseguire se si modifica `database.sql`

Servono circa 45 minuti. Le voci dei menu possono cambiare nome.

## 1. Database (Supabase)

1. Crea un account su <https://supabase.com> e attiva la **verifica in due passaggi**: chi entra lì vede tutto.
2. Crea un progetto con regione in **Europa** (per esempio Francoforte).
3. Apri `database.sql` con un editor di testo, sostituisci `LA-TUA-EMAIL` con il tuo indirizzo, incolla
   tutto in **SQL Editor** e premi **Run**.

## 2. Accessi

In **Authentication**:

1. **Sign In / Providers**: lascia attivo solo **Email**, con **Confirm email** attivo. Registrazioni
   permesse, accesso anonimo spento.
2. Nelle opzioni di Email: durata del codice **600** secondi, lunghezza **8** cifre.
3. **Hooks › Before User Created**: tipo Postgres, schema `public`, funzione `solo_invitati`. Così chi non
   hai invitato non può nemmeno registrarsi.
4. **Emails › Templates**: in **Confirm signup** e **Magic Link** sostituisci il testo con:

   ```html
   <p>Il tuo codice per entrare è:</p>
   <h2>{{ .Token }}</h2>
   <p>Vale dieci minuti. Se non l'hai chiesto tu, ignora questa email.</p>
   ```

5. **Emails › SMTP**: la posta inclusa in Supabase serve solo per le prove e non scrive ai clienti. Per loro
   serve un servizio di invio collegato al tuo dominio, per esempio Resend.

## 3. Sito

1. In Supabase, **Project Settings › API Keys**: copia l'indirizzo del progetto e la chiave **publishable**.
   Non usare mai la chiave **secret**.
2. Scrivili in `sito/config.js`, insieme al nome del tuo studio.
3. Su Cloudflare: **Workers & Pages › Create › Pages › Upload assets**, e trascina la cartella `sito`.
4. Collega il tuo dominio, per esempio `clienti.tuodominio.it`.

Se usi un altro servizio, controlla che rispetti il file `_headers`: contiene le protezioni del sito.

## 4. App

**Ciak › ingranaggio › Portale clienti**: indirizzo del progetto, chiave publishable, la tua email, poi il
codice che ricevi.

- In una clip tocca **Pubblicazione**: data, piattaforma, testo, video montato, **Visibile al cliente**.
- Nella scheda di un cliente, **Accesso al portale**: aggiungi o togli gli indirizzi.

## 5. Prima di invitare un cliente vero

1. Crea due clienti finti e dai accesso a due tuoi indirizzi diversi.
2. Pubblica una clip per ciascuno.
3. Entra con il primo: devi vedere solo la sua clip. Ripeti con il secondo.
4. Prova un indirizzo mai invitato: non deve arrivare nessun codice.
5. Togli l'accesso al primo mentre è collegato e ricarica: non deve vedere più nulla.

## Come è protetto

- I permessi stanno nel database: anche chi aggira la pagina riceve solo i propri dati.
- Valgono solo le sessioni aperte con un codice via email, mai con una password.
- Anteprime in un archivio privato, con link che scadono dopo dieci minuti.
- Online vanno solo titolo, testo, data, piattaforma, stato e anteprima delle clip visibili. Pagamenti,
  contatti, note e copione restano nell'app.

Cosa non può impedire: che un cliente registri lo schermo, inoltri il codice ad altri o si faccia rubare
la casella email. La tua casella è la chiave di tutto: proteggila con la verifica in due passaggi.
