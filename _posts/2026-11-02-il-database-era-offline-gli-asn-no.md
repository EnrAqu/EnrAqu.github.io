---
title: "Il database era offline, gli ASN no"
date: 2026-11-02 00:00:00 +0100
categories: [Microservices]
tags: [idempotenza, messaging, retry, dotnet, distributed-systems, azure-dal-campo]
mermaid: true
---

# Il database era offline, gli ASN no

Il retry è una di quelle cose che aggiungi per dormire meglio. Il database non risponde? Tranquillo, il messaggio si riprova da solo. ☕

Poi scopri che a ogni tentativo riprovava anche **tutto quello che veniva prima del database**. Compresa la chiamata che creava una spedizione in arrivo nel sistema di qualcun altro.

Oggi niente incidente fresco di giornata: si va di **flashback**. 📼 Questa volta non ho numeri, query o grafici da mostrarvi, ma solo perché il caso è di qualche anno fa. Ogni tanto mi sembra giusto anche ricordare, senza prove alla mano. Per questa volta mi perdonerete.

## Il problema

*Dissolvenza, musichetta, qualche anno fa.*

Il flusso, sulla carta, era banale. Arrivava un messaggio e un handler faceva due cose:

1. chiamava un endpoint esterno che **creava un ASN**;
2. scriveva la response, con il numero dell'ASN, **sul nostro database**.

> ASN sta per *Advance Shipping Notice*: è l'avviso che dice al magazzino "sta arrivando questa merce, in queste quantità". Quando la merce arriva, si riceve a fronte di quell'ASN.
{: .prompt-info }

Il codice originale non ce l'ho più davanti, ma ricostruito a memoria e semplificato il senso era questo:

```csharp
public class CreateAsnHandler(IAsnApi asnApi, IAsnRepository repository)
{
    public async Task Handle(CreateAsn command, CancellationToken ct)
    {
        // 1. effetto esterno: da qui in poi l'ASN esiste
        var response = await asnApi.CreateAsync(command, ct);

        // 2. effetto interno: se il db è offline, eccezione 💥
        await repository.SaveAsync(command.ShipmentId, response.AsnNumber, ct);
    }
}
```

Poi il database è andato offline. L'endpoint invece stava benissimo, e quindi:

- la chiamata andava a buon fine e l'ASN veniva creato;
- la scrittura sul database falliva e il messaggio andava in errore;
- il messaggio veniva riprovato, **dall'inizio**;
- dopo 5 tentativi c'erano **5 ASN per la stessa spedizione**.

La merce però era una sola. Ripetilo per i messaggi passati in quel momento e ottieni tanti ASN creati, molti dei quali **mai ricevuti**. Con buona pace dello stock. 🙃

## L'analisi

### Il retry non riprende, ricomincia

Il retry di un messaggio non sa a che riga eri arrivato. Riconsegna il messaggio e l'handler riparte da capo, con tutti i suoi effetti.

```mermaid
sequenceDiagram
    participant Q as Coda
    participant H as Handler
    participant E as Endpoint ASN
    participant D as Database
    loop 5 tentativi
        Q->>H: CreateAsn
        H->>E: crea ASN
        E-->>H: ok, ASN nuovo
        H->>D: salva la response
        D--xH: offline
        H-->>Q: errore, riprova
    end
    Note over E: 5 ASN creati
    Note over D: 0 ASN salvati
```

La parte peggiore è l'ultima riga: gli ASN esistono, ma **noi non ne sappiamo niente**. L'unico posto dove avremmo scritto il loro numero era quello che non rispondeva.

E se il database torna su a metà strada, il risultato è più subdolo. Questa tabella non viene dai log di allora, è solo la logica dell'handler messa in fila:

| Quando torna il database | ASN creati | ASN salvati da noi | ASN orfani |
|---|---|---|---|
| subito, al 1° tentativo | 1 | 1 | 0 ✅ |
| al 3° tentativo | 3 | 1 | 2 |
| dopo il 5° tentativo | 5 | 0 | 5 |

Nel caso in mezzo il messaggio **finisce bene**. Nessun errore finale e un numero di ASN salvato correttamente. Solo che di là ce ne sono altri due. 🔍

### Non era colpa del database

La tentazione è dire "il database era giù, pazienza". Ma i database vanno offline: manutenzioni, failover, rete. Il retry esiste proprio per quello.

Il difetto era nostro: avevamo messo **due effetti con regole diverse dentro la stessa unità di retry**.

| | Chiamata all'endpoint | Scrittura sul database |
|---|---|---|
| Dove agisce | sistema esterno | da noi |
| Si può annullare con una transazione? | no | sì |
| Ripeterla è innocuo? | **no**, crea un altro ASN | sì, se la scrivi bene |

Nessuna transazione copre entrambi: il rollback del database non cancella un ASN creato in un altro sistema. E se l'operazione non è **idempotente**, cioè se farla due volte non equivale a farla una volta, ogni retry è un nuovo effetto nel mondo reale.

> Prima di mettere un retry su un handler, guarda **tutto** quello che c'è dentro, non solo la riga che può fallire. La domanda giusta è: "se riparte da capo dopo questa riga, cosa succede due volte?"
{: .prompt-tip }

## La soluzione

Fine del flashback, si torna al presente. Quella che segue non è la cronaca del fix di allora: è **come lo imposterei oggi**, partendo dall'errore di fondo, cioè quei due passi nello stesso handler.

### Passo 1: due handler, due retry

Il primo handler chiama l'endpoint e pubblica un messaggio con la response. Il secondo prende quel messaggio e scrive sul database.

```csharp
// Handler 1: crea l'ASN, non sa che esiste un database
public class CreateAsnHandler(IAsnApi asnApi, IMessageBus bus)
{
    public async Task Handle(CreateAsn command, CancellationToken ct)
    {
        var response = await asnApi.CreateAsync(command, ct);

        await bus.PublishAsync(
            new AsnCreated(command.ShipmentId, response.AsnNumber), ct);
    }
}

// Handler 2: salva l'ASN, non sa che esiste un endpoint
public class SaveAsnHandler(IAsnRepository repository)
{
    public Task Handle(AsnCreated message, CancellationToken ct) =>
        repository.SaveIfMissingAsync(message.ShipmentId, message.AsnNumber, ct);
}
```

```mermaid
flowchart LR
    A["CreateAsn"] --> B["Handler 1:<br/>chiama l'endpoint"]
    B --> C["AsnCreated<br/>(con il numero dell'ASN)"]
    C --> D["Handler 2:<br/>scrive sul db"]
    D -->|"db offline"| C
    D -->|"ok"| E["Salvato ✅"]
```

Con il database offline, adesso si ripete **solo la scrittura**. E se finiscono anche i tentativi del secondo handler, il messaggio che resta nella dead letter contiene già il numero dell'ASN: quando il database torna, lo rimetti in coda e hai finito, senza creare niente di nuovo.

### Passo 2: il secondo handler deve reggere i doppioni

Una coda *at-least-once* può consegnare lo stesso messaggio più di una volta, quindi anche la scrittura deve essere ripetibile. Un vincolo sulla chiave fa il grosso del lavoro:

```sql
CREATE TABLE dbo.ShipmentAsn (
    ShipmentId  varchar(50) NOT NULL PRIMARY KEY,  -- una spedizione, un ASN
    AsnNumber   varchar(50) NOT NULL
);

INSERT INTO dbo.ShipmentAsn (ShipmentId, AsnNumber)
SELECT @ShipmentId, @AsnNumber
WHERE NOT EXISTS (
    SELECT 1 FROM dbo.ShipmentAsn WHERE ShipmentId = @ShipmentId
);
```

Se due consegne arrivano insieme, una delle due può comunque sbattere contro la chiave primaria. Va bene così: il vincolo è lì apposta, e al giro dopo il `NOT EXISTS` trova la riga.

> Se la riga c'è già ma con un `AsnNumber` **diverso**, non ignorarla in silenzio: vuol dire che da qualche parte è nato un ASN doppio. È il momento giusto per un log di warning, non per un'alzata di spalle.
{: .prompt-warning }

### Passo 3: chiudere il buco che resta

Separare gli handler **non rende idempotente la creazione dell'ASN**. Restringe la finestra in cui può andare male, ma la finestra c'è ancora:

- l'endpoint crea l'ASN, ma la response si perde in un **timeout**;
- l'endpoint risponde, ma il processo muore **prima di pubblicare** `AsnCreated`.

In tutti e due i casi il primo handler riparte e crea un secondo ASN. Per chiudere il buco serve che anche chi sta dall'altra parte possa riconoscere la richiesta. In ordine di preferenza:

1. **Chiave di idempotenza.** Se l'endpoint la supporta, gli mandi una chiave che resta uguale a ogni tentativo, e lui restituisce l'ASN già creato.
2. **Riferimento esterno univoco.** Se l'ASN ha un campo per il tuo riferimento e il sistema rifiuta i duplicati, il secondo tentativo fallisce in modo riconoscibile.
3. **Cerca prima di creare.** Chiedi se esiste già un ASN per quella spedizione, e crealo solo se manca. Funziona, ma tra la ricerca e la creazione due tentativi paralleli possono ancora infilarsi.

Per la prima opzione, il dettaglio che conta è da dove arriva la chiave:

```csharp
// ❌ chiave nuova a ogni tentativo: non protegge da niente
request.Headers.Add("Idempotency-Key", Guid.NewGuid().ToString());

// ✅ chiave legata all'operazione: uguale a ogni retry
request.Headers.Add("Idempotency-Key", $"create-asn-{command.ShipmentId}");
```

> `Idempotency-Key` non è magia: se l'endpoint non la gestisce, è un header come un altro che viene ignorato. Non dare per scontato che sia supportata: controlla la documentazione e prova a mandare due volte la stessa richiesta in un ambiente di test.
{: .prompt-warning }

### E la duplicate detection della coda?

Qui no. Su Azure Service Bus, per esempio, la *duplicate detection* scarta i messaggi **inviati** due volte con lo stesso `MessageId`. In un caso come questo il messaggio è uno solo, **riconsegnato** più volte perché l'handler fallisce. Per la coda è tutto regolare.

## Gli effetti

Anche qui niente misure: sono le conseguenze del design, con i suoi pro e contro.

- ✅ Un database offline **non crea più ASN**: si ripete la scrittura, non la chiamata.
- ✅ Il numero dell'ASN **non si perde**: viaggia nel messaggio, anche quando il messaggio finisce in dead letter.
- ✅ Ogni handler può avere la **sua politica di retry**: tanti tentativi con attese crescenti per il database, molta più prudenza per l'endpoint.
- ⚠️ La finestra tra chiamata e pubblicazione **resta**, finché l'endpoint non riconosce i duplicati. I due handler da soli riducono il problema, non lo eliminano.
- ⚠️ C'è un momento in cui l'ASN esiste e il nostro database **ancora non lo sa**. Chi legge quella tabella deve metterlo in conto.
- ⚠️ La dead letter del secondo handler **va guardata**: ogni messaggio lì dentro è un ASN vero che da noi non risulta.
- ⚠️ Il fix vale solo dal deploy in poi. Gli ASN doppi già creati non spariscono: vanno riconciliati e chiusi nel sistema che li ha generati.

## TL;DR

> Se un handler chiama un endpoint **e poi** scrive sul database, il retry ripete tutti e due: con il database offline, 5 tentativi fanno 5 ASN. Separa i due effetti in due handler collegati da un messaggio che porta la response, così si ripete solo quello che è fallito. Rendi ripetibile la scrittura con un vincolo di unicità, e proteggi la creazione con una chiave di idempotenza che non cambia tra un tentativo e l'altro. Il retry è un ottimo amico, ma ha la memoria corta: ricomincia sempre da capo. 📦
{: .prompt-tip }

Se ti interessa cosa succede quando invece le code si riempiono troppo in fretta, c'è il post sulla [backpressure nella fabbrica di Babbo Natale]({% post_url 2025-12-25-Christmast-Post %}). 🎅
