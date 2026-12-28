from dataclasses import asdict, dataclass, field


@dataclass
class ErroCampo:
    campo: str
    codigo: str
    mensagem: str


@dataclass
class ErroApi(Exception):
    status: int
    codigo: str
    mensagem: str
    erros: list[ErroCampo] = field(default_factory=list)
    documento_id: str | None = None

    def corpo(self, request_id: str) -> dict:
        corpo = {
            "codigo": self.codigo,
            "mensagem": self.mensagem,
            "erros": [asdict(e) for e in self.erros],
            "request_id": request_id,
        }
        if self.documento_id:
            corpo["documento_id"] = self.documento_id
        return corpo


def invalido(erros: list[ErroCampo]) -> ErroApi:
    return ErroApi(422, "DADOS_INVALIDOS", f"{len(erros)} problema(s) encontrado(s). Nada foi emitido.", erros)
