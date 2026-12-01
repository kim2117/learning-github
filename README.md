# Global Elite EURUSD

This repository stores the MetaTrader 5 source files for the Global Elite EURUSD project.

## Source files

- `MQL5/Experts/GLOBAL_ELITE_EURUSD_V4.0.mq5` — latest EA source found locally. It includes managed position closure under hard risk locks; review its protections before use.
- `MQL5/Experts/GLOBAL_ELITE_EURUSD_V3.9.mq5` — earlier EA version observed on the demo terminal.
- `MQL5/Experts/GLOBAL_ELITE_AI_FILTER_V1_3.mq5` — analysis-only, rule-based signal filter. It does not place trades and is not a trained machine-learning model.
- `MQL5/Scripts/GLOBAL_ELITE_DATA_COLLECTOR_V4.1.mq5` — historical feature and outcome data collector.

The standard MetaTrader `Trade.mqh` dependency is provided by the MT5 installation and is not copied here. Compiled `.ex5` files and the local CSV dataset are not included; compile the source in MetaEditor and keep research data separate.

## Validation status

Previous V3.9 and V4.0 Strategy Tester runs had unreliable history quality and widespread tick/minute-bar mismatches. Their results are preliminary and do not establish profitability. The historical training CSV contains future-derived outcome columns; any ML pipeline must exclude those columns from its features and use chronological splits with an embargo at least as long as the label horizon.

Keep Algo Trading off while reviewing or validating changes. Use demo testing and preserve the existing risk protections. This code is provided for research and development, not as a guarantee of trading results.
