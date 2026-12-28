"""Configuração por variável de ambiente."""

import base64
import os
from dataclasses import dataclass

AMBIENTES = ("simulacao", "homologacao", "producao")


def _sim(nome: str, padrao: str = "false") -> bool:
    return os.getenv(nome, padrao).lower() in ("1", "true", "sim")


@dataclass
class Config:
    banco: str = os.getenv("DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/conector")
    ambiente: str = os.getenv("AMBIENTE", "simulacao")
    worker_embutido: bool = _sim("WORKER_EMBUTIDO", "true")
    webhook_local: bool = _sim("PERMITIR_WEBHOOK_LOCAL")
    url_publica: str = os.getenv("URL_PUBLICA", "/")
    chave_cofre: str = os.getenv("CHAVE_COFRE", "")
    ca_fisco: str = os.getenv("CA_FISCO", "")
    regras_rtc_arquivo: str = os.getenv("REGRAS_RTC_ARQUIVO", "")

    @property
    def simulado(self) -> bool:
        return self.ambiente == "simulacao"

    @property
    def tp_amb(self) -> str:
        """Código oficial do ambiente. Só `producao` gera documento com valor fiscal."""
        return "1" if self.ambiente == "producao" else "2"

    def conferir(self) -> None:
        from .fiscal.tabelas import regras_rtc

        regras_rtc()  # Arquivo inválido impede a inicialização; não usa tabela antiga em silêncio.
        if self.ambiente not in AMBIENTES:
            raise RuntimeError(f"AMBIENTE={self.ambiente} é inválido. Use {', '.join(AMBIENTES)}.")
        if not self.simulado:
            try:
                tamanho = len(base64.b64decode(self.chave_cofre, validate=True))
            except ValueError:
                tamanho = 0
            if tamanho != 32:
                raise RuntimeError(
                    "CHAVE_COFRE é obrigatória fora da simulação. Gere com: python -m conector gerar-chave"
                )
            if self.webhook_local:
                raise RuntimeError("PERMITIR_WEBHOOK_LOCAL só pode ser usado na simulação.")


config = Config()
