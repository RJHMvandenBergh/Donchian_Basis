# Donchian_Basis (MT5 / MQL5)

Eenvoudige Donchian-breakout-EA, long en/of short. Een basisbot voor nulmetingen: een vertrekpunt om latere aanpassingen tegen te vergelijken.

## Regels
- Long-entry: slot boven de hoogste high van de vorige `EntryLength` bars. Short-entry: slot onder de laagste low.
- Exit long: slot onder de laagste low van de vorige `ExitLength` bars. Exit short: slot boven de hoogste high.
- Kanalen bestaan uit afgesloten bars. Maximaal één positie.
- `CheckOnTickLevel = true` (standaard): entry en exit worden op elke tick gecontroleerd op de bid, ook binnen de bar. Maximaal één entry per richting per bar.
- `CheckOnTickLevel = false`: beoordeling op de slotkoers, uitvoering op de open van de volgende bar.
- In de regels hierboven betekent "slot" bij tickcontrole: de actuele koers.
- **Stoploss** bij het openen op het exit-kanaal: long op de laagste low, short op de hoogste high van de vorige `ExitLength` bars. De stoploss schuift niet mee; de exit op het kanaal blijft daarnaast gelden.
- Geen take profit, filters of trailing. Test eerst op een demorekening.

## Parameters
| Groep | Parameter | Standaard |
|---|---|---|
| Donchian | EntryLength | 20 |
| Donchian | ExitLength | 10 |
| Donchian | CheckOnTickLevel | true |
| Handel | TradeLong | true |
| Handel | TradeShort | false |
| Handel | Lots | 0.10 |
| Handel | MagicNumber | 260002 |

## Logging (vanaf versie 1.20)
Met `EnableLog = true` schrijft de EA CSV-logbestanden naar `Terminal\Common\Files` (runs, trades en dagstanden, plus een README met uitleg per kolom). Standaard staat logging uit en gedraagt de EA zich exact als zonder logging.

| Groep | Parameter | Standaard |
|---|---|---|
| Logging | EnableLog | false |
| Logging | LogPrefix | DonchianLog |

In de Strategy Tester zijn de UTC-kolommen leeg, omdat de tester geen tijdzone kent.

## Versies
- **1.30**: parameter `CheckOnTickLevel` (standaard aan); logformaat 3.
- **1.22**: vaste stoploss op het exit-kanaal bij het openen van de trade.
- **1.21**: logboek uitgebreid met `log_format_version`, `digits`, `point_size`, `contract_size`, `tick_value`, `initial_balance_usd`, `leverage`, `signal_bar_time_server`, `bars_to_mfe` en `bars_to_mae`.
- **1.20**: logfunctie toegevoegd (`EnableLog`, `LogPrefix`).
- **1.10**: parametergroepen, `TradeLong` en `TradeShort`.

## Installeren
Zet `Donchian_Basis.mq5` in `MQL5\Experts` en compileer in MetaEditor.
