#!/usr/bin/env python3
"""Strict-code-rules check (KR001-KR005) for Swift, for this project's strict code rules (see README).

Brace-based heuristics rather than a Swift parser: closures are measured as their own scope,
the way the Node check treats anonymous callbacks. Usage: tools/strict_check_swift.py [root]
"""
import re
import sys
from dataclasses import dataclass
from pathlib import Path

MAX_FILE_LINES = 300
MAX_FUNCTION_LINES = 30
MAX_NESTING = 2
MAX_PARAMETERS = 3
SCANNED_FOLDERS = ("Sources", "Tests")
MECHANICAL_PREFIXES = ("process", "execute", "run", "handle", "do", "perform")
VAGUE_WORDS = {"data", "info", "temp", "tmp", "obj", "helper", "helpers", "util", "utils",
               "manager", "stuff", "misc"}
GENERIC_FILE_WORDS = {"util", "utils", "helper", "helpers", "common", "misc", "stuff"}
PIECE_NUMBER = re.compile(r"([_-]\d+|(part|core|piece|section|chunk)\d+)$", re.IGNORECASE)

STRING_LITERAL = re.compile(r'"(?:\\.|[^"\\])*"')
LINE_COMMENT = re.compile(r"//.*$")
FUNCTION_HEADER = re.compile(r"\b(func|init|deinit|subscript)\b|\bvar\s+\w+\s*:[^=]*$|^(get|set|willSet|didSet)$")
CONTROL_HEADER = re.compile(r"\b(if|guard|for|while|switch|repeat|do|catch|else|defer)\b")
TYPE_HEADER = re.compile(r"\b(struct|class|enum|extension|protocol|actor)\b")
DECLARED_NAME = re.compile(r"\b(?:let|var|func|struct|class|enum|protocol|typealias)\s+`?(\w+)")
FUNC_SIGNATURE = re.compile(r"\bfunc\s+(\w+)[^(]*\(")
IGNORE_MARKER = re.compile(r"strict-rules:\s*ignore\s+(KR\d{3})\s+\S+")
CAMEL_WORD = re.compile(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+")
PAREN_DEPTH = {"(": 1, ")": -1}
GROUPING_DEPTH = {"(": 1, ")": -1, "[": 1, "]": -1, "<": 1, ">": -1}


@dataclass
class Finding:
    path: Path
    line: int
    rule: str
    message: str


@dataclass
class Scope:
    kind: str
    start_line: int
    control_depth: int


@dataclass
class Signature:
    name: str
    line: int
    parameters: list


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.cwd()
    findings = [finding for path in swift_files(root) for finding in check_file(path, root)]
    print_report(findings)
    return 1 if findings else 0


def swift_files(root):
    for folder in SCANNED_FOLDERS:
        yield from sorted((root / folder).rglob("*.swift"))


def check_file(path, root):
    relative = path.relative_to(root)
    raw_lines = path.read_text(encoding="utf-8").splitlines()
    code_lines = [strip_strings_and_comments(line) for line in raw_lines]
    findings = check_file_length(relative, raw_lines) + check_file_name(relative)
    findings += ScopeTracker(relative).measure(code_lines)
    findings += check_signatures(relative, code_lines)
    findings += check_declared_names(relative, code_lines)
    return [finding for finding in findings if not is_silenced(finding, raw_lines)]


def strip_strings_and_comments(line):
    return LINE_COMMENT.sub("", STRING_LITERAL.sub('""', line))


def check_file_length(relative, raw_lines):
    if len(raw_lines) <= MAX_FILE_LINES:
        return []
    return [Finding(relative, 1, "KR001", f"file has {len(raw_lines)} lines (max {MAX_FILE_LINES}); split by behaviour")]


def check_file_name(relative):
    words = {word.lower() for word in CAMEL_WORD.findall(relative.stem)}
    if words & GENERIC_FILE_WORDS or PIECE_NUMBER.search(relative.stem):
        return [Finding(relative, 1, "KR004", f"file name '{relative.name}' is generic or numbered")]
    return []


class ScopeTracker:
    def __init__(self, relative):
        self.relative = relative
        self.stack = []
        self.findings = []

    def measure(self, code_lines):
        previous_line = ""
        for number, line in enumerate(code_lines, start=1):
            self.consume_line(number, line, previous_line)
            previous_line = line if line.strip() else previous_line
        return self.findings

    def consume_line(self, number, line, previous_line):
        segment_start = 0
        for index, character in brace_positions(line):
            if character == "{":
                header = line[segment_start:index].strip() or trailing_segment(previous_line)
                self.open_scope(number, header)
            else:
                self.close_scope(number)
            segment_start = index + 1

    def open_scope(self, number, header):
        kind = classify_header(header)
        parent_depth = self.stack[-1].control_depth if self.stack else 0
        depth = parent_depth + 1 if kind == "control" else 0
        self.stack.append(Scope(kind, number, depth))
        if depth > MAX_NESTING:
            self.findings.append(Finding(self.relative, number, "KR003", f"nesting depth {depth} (max {MAX_NESTING})"))

    def close_scope(self, number):
        if not self.stack:
            return
        scope = self.stack.pop()
        body_lines = number - scope.start_line - 1
        if scope.kind == "function" and body_lines > MAX_FUNCTION_LINES:
            message = f"function body is {body_lines} lines (max {MAX_FUNCTION_LINES})"
            self.findings.append(Finding(self.relative, scope.start_line, "KR002", message))


def brace_positions(line):
    return [(index, character) for index, character in enumerate(line) if character in "{}"]


def trailing_segment(line):
    return re.split(r"[{}]", line)[-1].strip()


def classify_header(header):
    if FUNCTION_HEADER.search(header):
        return "function"
    if CONTROL_HEADER.search(header):
        return "control"
    if TYPE_HEADER.search(header):
        return "type"
    return "function"  # closures are measured on their own, like functions


def check_signatures(relative, code_lines):
    findings = []
    for line_index, line in enumerate(code_lines):
        match = FUNC_SIGNATURE.search(line)
        if match:
            text = parameter_text(code_lines, line_index, match.end())
            findings += judge_signature(relative, Signature(match.group(1), line_index + 1, split_parameters(text)))
    return findings


def parameter_text(code_lines, line_index, start):
    remainder = "\n".join(code_lines[line_index:])[start:]
    depth = 1
    for index, character in enumerate(remainder):
        depth += PAREN_DEPTH.get(character, 0)
        if depth == 0:
            return remainder[:index]
    return remainder


def split_parameters(text):
    parts, current, depth = [], [], 0
    for character in text.replace("->", "  "):
        depth += GROUPING_DEPTH.get(character, 0)
        if character == "," and depth == 0:
            parts.append("".join(current))
            current = []
            continue
        current.append(character)
    parts.append("".join(current))
    return [part.strip() for part in parts if part.strip()]


def judge_signature(relative, signature):
    findings = []
    if len(signature.parameters) > MAX_PARAMETERS:
        message = f"'{signature.name}' takes {len(signature.parameters)} parameters (max {MAX_PARAMETERS})"
        findings.append(Finding(relative, signature.line, "KR005", message))
    if has_mechanical_prefix(signature.name):
        findings.append(Finding(relative, signature.line, "KR004", f"'{signature.name}' names mechanics, not intent"))
    for name in parameter_names(signature.parameters):
        if is_vague(name):
            findings.append(Finding(relative, signature.line, "KR004", f"parameter '{name}' is vague"))
    return findings


def parameter_names(parameters):
    return [token for parameter in parameters for token in parameter.split(":", 1)[0].split() if token != "_"]


def check_declared_names(relative, code_lines):
    return [
        Finding(relative, number, "KR004", f"'{match.group(1)}' is vague")
        for number, line in enumerate(code_lines, start=1)
        for match in DECLARED_NAME.finditer(line)
        if is_vague(match.group(1))
    ]


def is_vague(name):
    return any(word.lower() in VAGUE_WORDS for word in CAMEL_WORD.findall(name))


def has_mechanical_prefix(name):
    return any(
        name == prefix or (name.startswith(prefix) and name[len(prefix)].isupper())
        for prefix in MECHANICAL_PREFIXES
    )


def is_silenced(finding, raw_lines):
    nearby = raw_lines[max(finding.line - 2, 0):finding.line]
    return any(marker.group(1) == finding.rule for line in nearby for marker in IGNORE_MARKER.finditer(line))


def print_report(findings):
    for finding in sorted(findings, key=lambda item: (str(item.path), item.line)):
        print(f"{finding.path}:{finding.line}  {finding.rule}  {finding.message}")
    print(f"\n{len(findings)} finding(s)" if findings else "strict check: clean")


if __name__ == "__main__":
    sys.exit(main())
