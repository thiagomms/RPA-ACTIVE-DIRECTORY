#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Adiciona uma linha ao Excel de historico de solicitacoes (openpyxl).
Usado pelo PowerShell ao enviar pedido na fila RPA-AD.
"""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

HEADERS = [
    "Protocolo",
    "DataHora",
    "TipoSolicitacao",
    "Solicitante",
    "Maquina",
    "NomeCompleto",
    "Login",
    "Grupo",
    "SenhaSolicitada",
    "Observacao",
    "AvisoDuplicata",
    "Status",
    "ArquivoJson",
]


def append_row_to_workbook(excel_path: Path, row: dict[str, str]) -> None:
    """Cria o arquivo com cabecalho ou acrescenta uma linha na planilha ativa."""
    try:
        import openpyxl
        from openpyxl import Workbook
    except ImportError as exc:
        raise RuntimeError(
            "Modulo openpyxl nao instalado. Execute: pip install -r requirements.txt"
        ) from exc

    if excel_path.exists():
        workbook = openpyxl.load_workbook(excel_path)
        worksheet = workbook.active
        if worksheet.max_row == 0:
            worksheet.append(HEADERS)
    else:
        excel_path.parent.mkdir(parents=True, exist_ok=True)
        workbook = Workbook()
        worksheet = workbook.active
        worksheet.title = "Solicitacoes"
        worksheet.append(HEADERS)

    values = [str(row.get(column, "") or "") for column in HEADERS]
    worksheet.append(values)
    workbook.save(excel_path)


def append_with_retry(excel_path: Path, row: dict[str, str], retries: int = 5) -> None:
    """Tenta gravar com pequenas pausas (arquivo em rede pode estar bloqueado)."""
    last_error: Exception | None = None
    for attempt in range(1, retries + 1):
        try:
            append_row_to_workbook(excel_path, row)
            return
        except Exception as exc:  # noqa: BLE001
            last_error = exc
            if attempt < retries:
                time.sleep(0.4 * attempt)
    if last_error:
        raise last_error


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Acrescenta linha ao Excel de historico de solicitacoes."
    )
    parser.add_argument("--excel", required=True, help="Caminho do arquivo .xlsx")
    parser.add_argument("--row-json", default="", help="JSON com os campos da linha")
    parser.add_argument("--row-file", default="", help="Arquivo UTF-8 com JSON da linha")
    parser.add_argument("--retries", type=int, default=5, help="Tentativas em caso de bloqueio")
    args = parser.parse_args()

    excel_path = Path(args.excel)
    raw_json = ""
    if args.row_file:
        row_path = Path(args.row_file)
        if not row_path.is_file():
            print(f"ERRO: Arquivo JSON nao encontrado: {row_path}", file=sys.stderr)
            return 2
        raw_json = row_path.read_text(encoding="utf-8-sig").strip()
    elif args.row_json:
        raw_json = args.row_json.strip()
    else:
        print("ERRO: Informe --row-file ou --row-json.", file=sys.stderr)
        return 2

    try:
        row = json.loads(raw_json)
        if not isinstance(row, dict):
            raise ValueError("row-json deve ser um objeto JSON.")
    except json.JSONDecodeError as exc:
        print(f"ERRO: JSON invalido: {exc}", file=sys.stderr)
        return 2

    try:
        append_with_retry(excel_path, row, retries=max(1, args.retries))
    except Exception as exc:  # noqa: BLE001
        print(f"ERRO: {exc}", file=sys.stderr)
        return 1

    print(f"OK: linha gravada em {excel_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
