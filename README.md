# Donchian_Basis (MT5 / MQL5)

Eenvoudige Donchian-breakout-EA, long en/of short.

## Regels
- Long-entry: slot boven de hoogste high van de vorige `EntryLength` bars. Short-entry: slot onder de laagste low.
- Exit long: slot onder de laagste low van de vorige `ExitLength` bars. Exit short: slot boven de hoogste high.
- Beoordeling op afgesloten bars, uitvoering op de open van de volgende bar. Maximaal één positie.
- **Geen stoploss**, take profit, filters of trailing. Test eerst op een demorekening.

## Parameters
| Groep | Parameter | Standaard |
|---|---|---|
| Donchian | EntryLength | 20 |
| Donchian | ExitLength | 10 |
| Handel | TradeLong | true |
| Handel | TradeShort | false |
| Handel | Lots | 0.10 |
| Handel | MagicNumber | 260002 |

## Installeren
Zet `Donchian_Basis.mq5` in `MQL5\Experts` en compileer in MetaEditor.
