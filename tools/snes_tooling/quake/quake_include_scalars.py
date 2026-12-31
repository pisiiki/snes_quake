"""Read literal integer definitions from generated assembly includes."""

import re


def integer_definitions(text: str) -> dict[str, int]:
    """Read generated scalar assignments; expressions are not evaluated."""
    result = {}
    for match in re.finditer(r'^[ \t]*([A-Za-z_][A-Za-z_0-9]*)[ \t]*=[ \t]*(\$[0-9A-Fa-f]+|[0-9]+)[ \t]*(?:;[^\r\n]*)?\r?$', text, re.M):
        name, literal = match.groups()
        if name in result:
            raise ValueError(f'duplicate generated include scalar: {name}')
        result[name] = int(literal[1:], 16) if literal.startswith('$') else int(literal)
    return result
