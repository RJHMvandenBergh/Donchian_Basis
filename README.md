# Donchian_Basis (MT5 / MQL5)

Eenvoudige Donchian-breakout-EA, long en/of short. Een basisbot voor nulmetingen: een vertrekpunt om latere aanpassingen tegen te vergelijken.

## Regels
- Long-entry: slot boven de hoogste high van de vorige `EntryLength` bars. Short-entry: slot onder de laagste low.
- Exit long: slot onder de laagste low van de vorige `ExitLength` bars. Exit short: slot boven de hoogste high.
- Kanalen bestaan uit afgesloten bars. Maximaal één positie.
- `CheckOnTickLevel = true` (standaard): entry en exit worden op elke tick gecontroleerd op de bid, ook binnen de bar. Maximaal één entry per richting per bar.
- `CheckOnTickLevel = false`: beoordeling op de slotkoers, uitvoering op de open van de volgende bar.
- In de regels hierboven betekent "slot" bij tickcontrole: de actuele koers.
- **Stoploss** bij het openen op het exit-kanaal: long op de laagste low, short op de hoogste high van de vorige `ExitLength` bars. Zonder chandelier schuift de stoploss niet mee; de exit op het kanaal blijft daarnaast gelden.
- Optioneel (`UseChandelier`, standaard uit): chandelier stop die op tickbasis trailt op `factor × ATR` vanaf de beste koers sinds entry. Hij scherpt de stoploss alleen aan. Met `ChandelierMode = auto` start hij op de Donchian-exit; de ATR-afstand volgt daaruit per trade. Na een chandelier-exit geen nieuwe entry in dezelfde richting in dezelfde bar. De SL bij de broker wordt pas gewijzigd vanaf `ChandelierMinStep × ATR` verbetering (0 = altijd); de EA bewaakt zelf het exacte niveau, dus bij uitval van de terminal loopt de SL bij de broker maximaal die stap achter.
- Drie exit-varianten:

| Variant | UseDonchianExit | UseChandelier |
|---|---|---|
| Alleen Donchian-exit (standaard) | true | false |
| Donchian-exit en chandelier | true | true |
| Alleen chandelier | false | true |

  Beide uit is niet toegestaan. Zonder Donchian-exit start de SL bij `auto` nog op het Donchian-niveau (`ExitLength`), bij een vaste factor direct op `factor × ATR`.
- Geen take profit. Twee optionele instapfilters (standaard uit), zie hieronder. Test eerst op een demorekening.

## Instapfilters
| Filter | Instappen alleen als | Standaard |
|---|---|---|
| Choppiness (`UseCI`) | CI < `CI_Level` (meer trend dan zijwaarts) | uit; D1, periode 250, niveau 52 |
| Efficiency Ratio (`UseER`) | ER > `ER_Norm` / wortel(`ER_Period`) (bij 250: 0.0505) | uit; D1, periode 250, norm 0.798 |

- CI = 100 × log10(som van TR over n bars / (hoogste high − laagste low over n bars)) / log10(n), met TR = max(high − low, |high − vorige close|, |low − vorige close|).
- ER = |close[1] − close[1+n]| / som van |close[i] − close[i+1]| voor i = 1 tot n.
- Alleen gesloten bars van `CI_Timeframe` / `ER_Timeframe`, nooit de lopende bar.
- Staan beide aan, dan moeten beide de instap toestaan. Ze gelden alleen voor nieuwe instappen: een open trade wordt er niet door gesloten.
- Is er te weinig koersgeschiedenis voor een aangezet filter, dan volgt er geen instap.

## Positiegrootte (risicomanager)
| RiskMode | Lotgrootte |
|---|---|
| 1. Vaste lotgrootte (standaard) | altijd `Lots` |
| 2. Max % van de balans | verlies op de stoploss = `RiskPercent` van de laagste van balans en vermogen (equity) |
| 3. Max % van de balans op ATR | verlies bij `RiskAtrMultiple × ATR(RiskAtrPeriod)` tegen de positie = `RiskPercent` van de laagste van balans en vermogen (equity) |

- Modus 2 en 3 rekenen met de laagste van balans en vermogen: open verlies verkleint de lots direct, open winst telt pas na sluiten mee.
- Modus 3 is bedoeld voor gebruik in een portfolio: elke markt weegt naar zijn beweeglijkheid. De stoploss bepaalt de lotgrootte niet, dus het verlies op de stoploss kan hoger of lager zijn dan `RiskPercent`.
- Afronding altijd naar beneden. Is het minimumlot te groot voor het risico, dan wordt niet geopend. De lotgrootte is begrensd door het maximumlot en de vrije marge.
- Gaps, slippage en commissie kunnen het werkelijke verlies groter maken.

## Parameters
| Groep | Parameter | Standaard |
|---|---|---|
| Donchian | EntryLength | 20 |
| Donchian | ExitLength | 10 |
| Donchian | CheckOnTickLevel | true |
| Donchian | UseDonchianExit | true |
| Chandelier | UseChandelier | false |
| Chandelier | ChandelierPeriod | 14 |
| Chandelier | ChandelierMode | auto (of vaste factor) |
| Chandelier | ChandelierFactor | 3.0 |
| Chandelier | ChandelierMinStep | 0.10 |
| Positiegrootte | RiskMode | 1. vaste lotgrootte |
| Positiegrootte | Lots | 0.10 |
| Positiegrootte | RiskPercent | 1.0 |
| Positiegrootte - ATR | RiskAtrPeriod | 14 |
| Positiegrootte - ATR | RiskAtrMultiple | 1.0 |
| Filter Choppiness (CI) | UseCI | false |
| Filter Choppiness (CI) | CI_Timeframe | D1 |
| Filter Choppiness (CI) | CI_Period | 250 |
| Filter Choppiness (CI) | CI_Level | 52 |
| Filter Efficiency Ratio (ER) | UseER | false |
| Filter Efficiency Ratio (ER) | ER_Timeframe | D1 |
| Filter Efficiency Ratio (ER) | ER_Period | 250 |
| Filter Efficiency Ratio (ER) | ER_Norm | 0.798 |
| Handel | TradeLong | true |
| Handel | TradeShort | false |
| Handel | MagicNumber | 260002 |

## Logging (vanaf versie 1.20)
Met `EnableLog = true` schrijft de EA CSV-logbestanden naar `Terminal\Common\Files` (runs, trades en dagstanden, plus een README met uitleg per kolom). Standaard staat logging uit en gedraagt de EA zich exact als zonder logging.

| Groep | Parameter | Standaard |
|---|---|---|
| Logging | EnableLog | false |
| Logging | LogPrefix | DonchianLog |

In de Strategy Tester zijn de UTC-kolommen leeg, omdat de tester geen tijdzone kent.

## Versies
- **1.71**: filterinstellingen in `_runs.csv`; logformaat 8.
- **1.70**: instapfilters Choppiness en Efficiency Ratio; `ci_at_entry` en `er_at_entry` in `_trades.csv`; logformaat 7.
- **1.61**: kolommen in `_runs.csv` hersteld.
- **1.60**: risicomanager met drie modi; logformaat 6.
- **1.50**: `UseDonchianExit`, zodat alleen de chandelier als exit kan; logformaat 5. Herstelt `exit_reason` wanneer de EA op dezelfde tick sluit en de andere kant opent.
- **1.40**: optionele chandelier stop (tickbasis, vaste factor of auto); logformaat 4.
- **1.30**: parameter `CheckOnTickLevel` (standaard aan); logformaat 3.
- **1.22**: vaste stoploss op het exit-kanaal bij het openen van de trade.
- **1.21**: logboek uitgebreid met `log_format_version`, `digits`, `point_size`, `contract_size`, `tick_value`, `initial_balance_usd`, `leverage`, `signal_bar_time_server`, `bars_to_mfe` en `bars_to_mae`.
- **1.20**: logfunctie toegevoegd (`EnableLog`, `LogPrefix`).
- **1.10**: parametergroepen, `TradeLong` en `TradeShort`.

## Installeren
Zet `Donchian_Basis.mq5` in `MQL5\Experts` en compileer in MetaEditor.
