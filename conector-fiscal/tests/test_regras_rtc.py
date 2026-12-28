import json
from datetime import date
from decimal import Decimal

import pytest

from conector.config import config
from conector.fiscal.tabelas import _ler_regras, regra_rtc


def regra(**campos):
    return {
        "inicio": "2026-01-01",
        "fim": "2026-12-31",
        "cbs": "0.90",
        "ibs_uf": "0.10",
        "ibs_mun": "0.00",
        "fonte": "LC 214/2025",
    } | campos


def test_tabela_configurada_mantem_limites(tmp_path, monkeypatch):
    arquivo = tmp_path / "regras.json"
    arquivo.write_text(json.dumps([regra()]), encoding="utf-8")
    monkeypatch.setattr(config, "regras_rtc_arquivo", str(arquivo))
    assert regra_rtc(date(2026, 12, 28)).cbs == Decimal("0.90")
    assert regra_rtc(date(2027, 1, 1)) is None


@pytest.mark.parametrize(
    "entradas",
    [
        [],
        [regra(cbs="NaN")],
        [regra(cbs="-1")],
        [regra(cbs="100.01")],
        [regra(cbs="0.901")],
        [regra(fim="2025-01-01")],
        [regra(fonte="")],
        [regra(), regra(inicio="2026-12-31")],
        [regra(extra="nao permitido")],
    ],
)
def test_tabela_invalida_impede_inicio(tmp_path, entradas):
    arquivo = tmp_path / "regras.json"
    arquivo.write_text(json.dumps(entradas), encoding="utf-8")
    with pytest.raises(RuntimeError, match="REGRAS_RTC_ARQUIVO inválido"):
        _ler_regras(str(arquivo))


def test_arquivo_ausente_nao_reaproveita_tabela_embarcada(tmp_path, monkeypatch):
    monkeypatch.setattr(config, "regras_rtc_arquivo", str(tmp_path / "nao-existe.json"))
    with pytest.raises(RuntimeError, match="REGRAS_RTC_ARQUIVO inválido"):
        config.conferir()
