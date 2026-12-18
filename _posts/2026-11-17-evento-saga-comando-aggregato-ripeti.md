---
title: "Evento, saga, comando, aggregato. Ripeti."
date: 2026-11-17 00:00:00 +0100
categories: [Microservices]
tags: [saga, eventi, comandi, ddd, messaging, distributed-systems, pensieri]
mermaid: true
---

# Evento, saga, comando, aggregato. Ripeti.

Questa volta nessun incidente. Nessun database offline, nessuna bolletta triplicata, nessuno svegliato di notte. Solo una regola che ho capito con il tempo. ☕

E non l'ho capita da un libro o dal codice: l'ho capita **dal monitoring**. Una vita fa, una volta che il monitoring era pronto e i messaggi si vedevano finalmente passare, ho notato che facevano sempre lo stesso giro. Cambiavano i nomi, non la forma. Da lì mi ci sono immerso a capofitto, finché non è diventato un mantra. 📈

## La regola

Eccola, tutta intera:

> Un **evento** accade → la **saga** reagisce e manda un **comando** → un **handler** lo riceve e agisce sull'**aggregato** → l'aggregato genera un **evento** → e si ricomincia.
{: .prompt-tip }

```mermaid
flowchart TD
    E["📣 Evento<br/>è successo qualcosa"] --> S["🧭 Saga<br/>e adesso?"]
    S --> C["✉️ Comando<br/>fai questa cosa"]
    C --> H["🔧 Handler<br/>carica, chiama, salva"]
    H --> A["🧱 Aggregato<br/>si può fare?"]
    A --> E
```

Fine. Potrei chiudere qui il post, ma vale la pena guardare i pezzi uno alla volta, perché ognuno fa **una cosa sola**:

| Pezzo | La sua domanda | Cosa non deve fare |
|---|---|---|
| **Evento** | cosa è successo? | chiedere qualcosa a qualcuno |
| **Saga** | e adesso cosa tocca? | contenere regole di business |
| **Comando** | cosa voglio che succeda? | dare per scontato che succederà |
| **Handler** | chi devo svegliare? | decidere |
| **Aggregato** | si può fare? | sapere cosa viene dopo |

La distinzione che conta di più è quella tra evento e comando, e si vede già dal nome:

- l'**evento** è un fatto, al passato: `OrdineRicevuto`. Possono ascoltarlo in tanti o nessuno, e non si può rifiutare: è già successo;
- il **comando** è un'intenzione, all'imperativo: `PreparaPizza`. Ha un solo destinatario, che può anche dire di no.

## L'esempio: una pizza a domicilio

Un cliente ordina una margherita. 🍕 Ci sono tre servizi, ognuno con il suo aggregato: il **portafoglio** del cliente, la **cucina** e la **consegna**.

| Evento | La saga manda | Aggregato | Nuovo evento |
|---|---|---|---|
| `OrdineRicevuto` | `AddebitaPagamento` | Portafoglio | `PagamentoAddebitato` |
| `PagamentoAddebitato` | `PreparaPizza` | Cucina | `PizzaPronta` |
| `PizzaPronta` | `ConsegnaPizza` | Consegna | `PizzaConsegnata` |
| `PizzaConsegnata` | niente, ha finito ✅ | | |

Leggila riga per riga: è sempre lo stesso giro.

### Un giro, in codice

Uso la sintassi di Rebus, ma è solo per avere qualcosa di concreto. Gli snippet sono ridotti all'osso.

**La saga** ascolta eventi e manda comandi. Non sa quanto credito ha il cliente né come si cuoce una pizza: sa solo cosa viene dopo.

```csharp
public class OrdineSaga(IBus bus) : Saga<OrdineSagaData>,
    IAmInitiatedBy<OrdineRicevuto>,
    IHandleMessages<PagamentoAddebitato>,
    IHandleMessages<PizzaPronta>,
    IHandleMessages<PizzaConsegnata>
{
    public async Task Handle(OrdineRicevuto e)
    {
        Data.OrdineId = e.OrdineId;
        await bus.Send(new AddebitaPagamento(e.OrdineId, e.ClienteId, e.Importo));
    }

    public Task Handle(PagamentoAddebitato e) => bus.Send(new PreparaPizza(e.OrdineId));

    public Task Handle(PizzaPronta e) => bus.Send(new ConsegnaPizza(e.OrdineId));

    public Task Handle(PizzaConsegnata e)
    {
        MarkAsComplete();
        return Task.CompletedTask;
    }

    // CorrelateMessages: ogni evento ritrova la sua saga tramite OrdineId
}
```

**L'handler** è un fattorino: carica l'aggregato, gli passa la richiesta, salva e pubblica quello che è successo.

```csharp
public class AddebitaPagamentoHandler(IPortafogli portafogli, IBus bus)
    : IHandleMessages<AddebitaPagamento>
{
    public async Task Handle(AddebitaPagamento cmd)
    {
        var portafoglio = await portafogli.Get(cmd.ClienteId);

        portafoglio.Addebita(cmd.OrdineId, cmd.Importo);

        await portafogli.Save(portafoglio);
        foreach (var evento in portafoglio.NuoviEventi)
            await bus.Publish(evento);
    }
}
```

**L'aggregato** è l'unico che decide. E qualunque cosa decida, lo racconta con un evento.

```csharp
public void Addebita(Guid ordineId, decimal importo)
{
    if (_ordiniAddebitati.Contains(ordineId)) return;   // già fatto: il messaggio è un doppione

    if (importo > _credito)
    {
        NuoviEventi.Add(new PagamentoRifiutato(ordineId));
        return;
    }

    _credito -= importo;
    _ordiniAddebitati.Add(ordineId);
    NuoviEventi.Add(new PagamentoAddebitato(ordineId));
}
```

### E se va storto?

La parte che mi piace di più: **anche l'errore segue la stessa regola**. Il credito non basta? Non è un'eccezione che risale la catena, è un fatto: `PagamentoRifiutato`. La saga lo riceve e decide cosa tocca adesso.

Il fattorino buca una gomma a pizza già pagata? Stesso giro, al contrario:

```mermaid
flowchart LR
    A["ConsegnaFallita"] --> B["Saga"]
    B --> C["RimborsaPagamento"]
    C --> D["Portafoglio"]
    D --> E["PagamentoRimborsato"]
```

È quella che nei libri si chiama **compensazione**. Non serve un meccanismo speciale: è un altro evento, un altro comando, un altro aggregato.

## Cambia tutto, tranne la regola

### Orchestrata o coreografata

Qui di solito partono le guerre di religione. La differenza, in fondo, è **dove abita chi reagisce**:

- **orchestrata**: c'è una saga centrale, come quella qui sopra. Ascolta tutti gli eventi e manda tutti i comandi. Il flusso si legge in un posto solo;
- **coreografata**: l'orchestratore non c'è. Ogni servizio ascolta gli eventi che gli interessano e reagisce da sé. La cucina sente `PagamentoAddebitato` e si dà da sola il comando `PreparaPizza`.

Nella coreografia il comando spesso non viaggia su una coda, perché resta dentro il servizio, e a volte è solo una chiamata a un metodo. Ma il passaggio c'è lo stesso: un evento arriva, qualcuno decide cosa farne, un aggregato agisce, ne esce un altro evento.

### Broker, linguaggi e framework

Stessa storia con gli strumenti. Cambia il vocabolario:

| | Comando (un destinatario) | Evento (chi vuole ascolta) |
|---|---|---|
| **Azure Service Bus** | coda | topic con subscription |
| **RabbitMQ** | exchange verso una coda | exchange verso tante code |
| **Rebus** | `bus.Send` | `bus.Publish` |
| **NServiceBus** | `context.Send` | `context.Publish` |

.NET o Java, la domanda da farsi è identica: *questo messaggio è un fatto o una richiesta? E chi decide cosa succede dopo?*

## Come ti accorgi che la stai rompendo

Se conosci il giro, i punti in cui si rompe saltano all'occhio. 🔍 Questi sono i segnali da cercare:

- ⚠️ **Un evento che dà ordini.** `InviaEmailEvent` è un comando travestito. Se chi lo pubblica si aspetta che qualcuno faccia qualcosa, non è un evento.
- ⚠️ **Una saga che sa troppo.** Se dentro c'è un `if (credito > importo)`, quella regola appartiene all'aggregato.
- ⚠️ **Un handler che fa due mestieri.** Chiama un endpoint *e poi* scrive sul database? Di come va a finire ho già scritto: [il database era offline, gli ASN no]({% post_url 2026-11-02-il-database-era-offline-gli-asn-no %}). 🙃
- ⚠️ **Un aggregato che conosce il passo dopo.** Se il portafoglio manda `PreparaPizza`, hai appena insegnato a un portafoglio a gestire una cucina.
- ⚠️ **Un passo che finisce in silenzio.** Nessun evento, né buono né cattivo: la saga resta lì ad aspettare per sempre.

## Prima il flow, poi il codice

Oggi questa regola è la base di ogni mia architettura, e ha cambiato l'ordine in cui guardo le cose: **sempre prima il flow, poi come è scritto il codice**.

Prima di aprire una classe, voglio poter scrivere la tabella della pizza: quale evento, quale comando, quale aggregato, quale nuovo evento. Se la tabella torna, il codice si può sempre sistemare. Se non torna, il codice più pulito del mondo farà benissimo la cosa sbagliata.

## Cosa la regola non fa

Se i messaggi passano tutti da qui, nella mia esperienza il resto viene molto più facile. Ma non è una magia, e un paio di cose restano a carico tuo:

- **i doppioni**: un messaggio può arrivare due volte. Per questo l'aggregato controlla se l'ordine è già stato addebitato;
- **salvare e pubblicare insieme**: se il processo muore tra `Save` e `Publish`, l'evento si perde e il giro si ferma. La risposta classica è l'*outbox*: salvi l'evento nella stessa transazione dei dati, e lo pubblichi subito dopo;
- **il tempo**: se un evento non arriva mai, qualcuno deve accorgersene. Un timeout nella saga è, indovina un po', un altro messaggio a cui reagire.

> E non serve ovunque. Se il tuo flusso è un form che salva una riga, una transazione sul database va benissimo. La regola serve quando i passi vivono in servizi diversi.
{: .prompt-info }

## TL;DR

> **Evento → saga → comando → handler → aggregato → evento.** L'evento racconta, la saga sceglie il prossimo passo, il comando chiede, l'handler porta, l'aggregato decide. Orchestrata o coreografata, RabbitMQ o Azure Service Bus, .NET o Java, Rebus o NServiceBus: cambiano i nomi, il giro è quello. Prima il flow, poi il codice. E quando un flusso non ti torna, prova a metterlo in questa riga: il pezzo che non ci sta è quasi sempre il primo posto in cui guardare. 🍕
{: .prompt-tip }
