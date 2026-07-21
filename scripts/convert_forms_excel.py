#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Converte export Excel do Microsoft Forms para CSV compatível com New-ADUsersFromCsv.ps1.
"""

from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from pathlib import Path


# Colunas geradas para o script de provisionamento no AD
OUTPUT_COLUMNS = [
    "NomeCompleto",
    "PrimeiroNome",
    "Sobrenome",
    "Grupos",
    "UsuarioModelo",
    "OU",
    "Departamento",
    "Cargo",
    "TipoSolicitacao",
    "Login",
    "FormsId",
]

# Mapeamento flexível dos cabeçalhos do Forms (normalizados em minúsculas)
HEADER_MAP = {
    "id": "forms_id",
    "tipo de solicitação": "tipo_solicitacao",
    "tipo de solicitacao": "tipo_solicitacao",
    "escolha uma das opções": "tipo_solicitacao",
    "escolha uma das opcoes": "tipo_solicitacao",
    "nome completo": "nome_completo",
    "nome completo2": "nome_completo_2",
    "primeiro nome": "primeiro_nome",
    "sobrenome": "sobrenome",
    "permissão / grupo": "grupo_1",
    "permissao / grupo": "grupo_1",
    "permissão / grupo 2": "grupo_2",
    "permissao / grupo 2": "grupo_2",
    "permissão / grupo2": "grupo_2",
    "permissao / grupo2": "grupo_2",
    "qual é seu login?": "login",
    "qual e seu login?": "login",
    "qual é seu login?2": "login_2",
    "qual e seu login?2": "login_2",
    "email": "email",
}


def resolve_field_key(header: str) -> str:
    """Resolve cabeçalho do Forms para chave interna (mapeamento fixo + heurísticas)."""
    if header in HEADER_MAP:
        return HEADER_MAP[header]

    if "escolha" in header and "op" in header:
        return "tipo_solicitacao"

    if header.startswith("tipo de solic"):
        return "tipo_solicitacao"

    if "permiss" in header and "grupo" in header:
        if header.endswith("2") or header.endswith(" 2"):
            return "grupo_2"
        return "grupo_1"

    if "login" in header:
        if header.endswith("2") or header.endswith("?2"):
            return "login_2"
        return "login"

    if "nome completo" in header:
        if header.endswith("2") or header.endswith(" 2"):
            return "nome_completo_2"
        return "nome_completo"

    if header == "primeiro nome" or header.startswith("primeiro nome"):
        return "primeiro_nome"

    return header

CREATE_KEYWORDS = (
    "criar novo usuário",
    "criar novo usuario",
    "criar usuario",
    "criar usuário",
    "criar usu",
)


def normalize_header(value) -> str:
    """Normaliza cabeçalho do Excel/Forms para comparação (minúsculas, sem quebras)."""
    if value is None:
        return ""
    text = str(value).replace("\n", " ").replace("\r", " ")
    text = re.sub(r"\s+", " ", text).strip().lower()
    return text


def load_group_mapping(map_path: Path) -> dict[str, str]:
    """Carrega mapeamento de rotulos -> grupo AD a partir de JSON exportado do Grupos-OP.psd1."""
    if not map_path.exists():
        raise FileNotFoundError(f"Arquivo de mapeamento não encontrado: {map_path}")

    with map_path.open("r", encoding="utf-8-sig") as handle:
        data = json.load(handle)

    if not isinstance(data, dict):
        raise ValueError("JSON de grupos inválido: esperado objeto chave/valor.")

    return {str(k).strip(): str(v).strip() for k, v in data.items()}


def map_group_label(label: str, group_mapping: dict[str, str]) -> str:
    """Converte rótulo amigável do Forms (ex.: ARGUS - Posto Fixo) para SG.AD."""
    cleaned = " ".join(str(label or "").split()).strip()
    if not cleaned:
        return ""

    if cleaned in group_mapping:
        return group_mapping[cleaned]

    upper = cleaned.upper()
    if upper.startswith("SG."):
        return cleaned

    raise ValueError(
        f"Permissão '{cleaned}' não mapeada. Atualize config\\Grupos-OP.psd1."
    )


def read_excel_rows(excel_path: Path) -> tuple[list[str], list[dict[str, str]]]:
    """Lê a primeira planilha do Excel e devolve cabeçalhos + linhas como dicionário."""
    try:
        import openpyxl
    except ImportError as exc:
        raise ImportError(
            "Módulo openpyxl não instalado. Execute: pip install -r requirements.txt"
        ) from exc

    workbook = openpyxl.load_workbook(excel_path, data_only=True)
    sheet = workbook.active

    max_row = sheet.max_row or 0
    if max_row < 2:
        workbook.close()
        return [], []

    header_row = next(sheet.iter_rows(min_row=1, max_row=1, values_only=True))
    headers = [normalize_header(cell) for cell in header_row]
    parsed_rows: list[dict[str, str]] = []

    for raw_row in sheet.iter_rows(min_row=2, max_row=max_row, values_only=True):
        if raw_row is None:
            continue

        row_dict: dict[str, str] = {}
        has_value = False

        for index, header in enumerate(headers):
            if not header:
                continue

            field_key = resolve_field_key(header)
            cell_value = raw_row[index] if index < len(raw_row) else None
            text_value = "" if cell_value is None else str(cell_value).strip()

            if text_value:
                has_value = True

            if field_key in row_dict and text_value:
                row_dict[field_key] = text_value
            elif field_key not in row_dict:
                row_dict[field_key] = text_value

        if has_value:
            parsed_rows.append(row_dict)

    workbook.close()
    return headers, parsed_rows


def pick_first_nonempty(row: dict[str, str], *keys: str) -> str:
    """Retorna o primeiro campo preenchido entre várias chaves possíveis."""
    for key in keys:
        value = row.get(key, "")
        if value:
            return value.strip()
    return ""


def is_create_request(tipo_solicitacao: str) -> bool:
    """Identifica solicitações de criação de usuário pelo texto do Forms."""
    normalized = normalize_header(tipo_solicitacao)
    if not normalized:
        return False

    if any(keyword in normalized for keyword in CREATE_KEYWORDS):
        return True

    return "criar" in normalized and "usuario" in normalized.replace("usuário", "usuario")


def convert_row(
    row: dict[str, str],
    group_mapping: dict[str, str],
    allow_any_type: bool = False,
) -> dict[str, str]:
    """Transforma uma linha do Forms no layout esperado pelo script PowerShell."""
    nome_completo = pick_first_nonempty(row, "nome_completo", "nome_completo_2")
    primeiro_nome = pick_first_nonempty(row, "primeiro_nome")
    sobrenome = pick_first_nonempty(row, "sobrenome")
    grupo_label = pick_first_nonempty(row, "grupo_1", "grupo_2")
    tipo = pick_first_nonempty(row, "tipo_solicitacao")

    if not allow_any_type and not is_create_request(tipo):
        raise ValueError(
            f"Linha FormsId={row.get('forms_id', '?')} ignorada: tipo '{tipo or '(vazio)'}' "
            "não é criação de usuário."
        )

    if not primeiro_nome or not sobrenome:
        raise ValueError(
            f"Linha FormsId={row.get('forms_id', '?')}: Primeiro nome e Sobrenome são obrigatórios."
        )

    if not grupo_label:
        raise ValueError(
            f"Linha FormsId={row.get('forms_id', '?')}: Permissão / grupo não informada."
        )

    if not nome_completo:
        nome_completo = f"{primeiro_nome} {sobrenome}".strip()

    return {
        "NomeCompleto": nome_completo,
        "PrimeiroNome": primeiro_nome,
        "Sobrenome": sobrenome,
        "Grupos": map_group_label(grupo_label, group_mapping),
        "UsuarioModelo": "",
        "OU": "",
        "Departamento": "",
        "Cargo": "",
        "TipoSolicitacao": tipo,
        "Login": pick_first_nonempty(row, "login", "login_2"),
        "FormsId": pick_first_nonempty(row, "forms_id"),
    }


def write_csv(output_path: Path, rows: list[dict[str, str]]) -> None:
    """Grava linhas convertidas em CSV UTF-8 com BOM (compatível com Excel no Windows)."""
    output_path.parent.mkdir(parents=True, exist_ok=True)

    with output_path.open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=OUTPUT_COLUMNS)
        writer.writeheader()
        writer.writerows(rows)


def convert_excel_to_csv(
    excel_path: Path,
    output_path: Path,
    group_mapping: dict[str, str],
    include_all_types: bool = False,
) -> tuple[int, int, list[str]]:
    """
    Converte Excel do Forms para CSV.
    Retorna: (linhas_convertidas, linhas_ignoradas, avisos).
    """
    _, rows = read_excel_rows(excel_path)

    if not rows:
        raise ValueError("Nenhuma resposta encontrada no Excel.")

    converted: list[dict[str, str]] = []
    skipped = 0
    warnings: list[str] = []

    for row in rows:
        tipo = pick_first_nonempty(row, "tipo_solicitacao")

        if not include_all_types and not is_create_request(tipo):
            skipped += 1
            warnings.append(
                f"Ignorado FormsId={row.get('forms_id', '?')} | tipo='{tipo or '(vazio)'}'"
            )
            continue

        try:
            converted.append(
                convert_row(row, group_mapping, allow_any_type=include_all_types)
            )
        except ValueError as exc:
            skipped += 1
            warnings.append(str(exc))

    if not converted:
        detail = " | ".join(warnings) if warnings else "Sem detalhes adicionais."
        raise ValueError(
            "Nenhuma linha válida para criação de usuário. "
            f"Verifique 'Tipo de Solicitação', 'Permissão / grupo' e config\\Grupos-OP.psd1. Detalhes: {detail}"
        )

    write_csv(output_path, converted)
    return len(converted), skipped, warnings


def parse_args() -> argparse.Namespace:
    """Define e interpreta argumentos de linha de comando."""
    parser = argparse.ArgumentParser(
        description="Converte export Excel do Microsoft Forms para CSV do provisionamento AD."
    )
    parser.add_argument("--excel", required=True, help="Caminho do arquivo .xlsx exportado.")
    parser.add_argument("--output", required=True, help="Caminho do CSV de saída.")
    parser.add_argument(
        "--groups-map",
        required=True,
        help="JSON com mapeamento rotulo -> grupo AD (gerado pelo PowerShell).",
    )
    parser.add_argument(
        "--include-all-types",
        action="store_true",
        help="Inclui linhas mesmo sem 'Criar novo usuário' (uso avançado).",
    )
    return parser.parse_args()


def main() -> int:
    """Ponto de entrada do conversor."""
    args = parse_args()

    excel_path = Path(args.excel).resolve()
    output_path = Path(args.output).resolve()
    groups_map_path = Path(args.groups_map).resolve()

    if not excel_path.exists():
        print(f"ERRO: Excel não encontrado: {excel_path}", file=sys.stderr)
        return 1

    try:
        group_mapping = load_group_mapping(groups_map_path)
        converted, skipped, warnings = convert_excel_to_csv(
            excel_path,
            output_path,
            group_mapping,
            include_all_types=args.include_all_types,
        )
    except Exception as exc:  # noqa: BLE001 - CLI amigável
        print(f"ERRO: {exc}", file=sys.stderr)
        return 1

    print(f"CSV gerado: {output_path}")
    print(f"Linhas convertidas: {converted} | Ignoradas: {skipped}")

    for warning in warnings:
        print(f"AVISO: {warning}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
