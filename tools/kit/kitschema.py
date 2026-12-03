# SPDX-License-Identifier: GPL-3.0-or-later
"""kitschema.py: check a JSON value against tools/kit/results.schema.json, in pure Python.

It knows the parts of JSON Schema that schema uses: type (one or a list), const, enum, pattern, minimum,
required, properties, additionalProperties (false or a schema), propertyNames, items. kittest.py and
ingest.py load it by its path, so both run with python3 -I.
"""
import re

_TYPES = {
    "object": lambda v: isinstance(v, dict),
    "array": lambda v: isinstance(v, list),
    "string": lambda v: isinstance(v, str),
    "boolean": lambda v: isinstance(v, bool),
    "integer": lambda v: isinstance(v, int) and not isinstance(v, bool),
    "number": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool),
    "null": lambda v: v is None,
}


def validate(value, schema, path="$"):
    """The problems with value against schema, as a list of strings (empty if it is valid)."""
    errors = []
    if "type" in schema:
        types = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        if not any(_TYPES[t](value) for t in types):
            return [f"{path}: is {type(value).__name__}, not {'/'.join(types)}"]
    if "const" in schema and value != schema["const"]:
        errors.append(f"{path}: is {value!r}, not {schema['const']!r}")
    if "enum" in schema and value not in schema["enum"]:
        errors.append(f"{path}: {value!r} is not one of {schema['enum']}")
    if "pattern" in schema and isinstance(value, str) and not re.search(schema["pattern"], value):
        errors.append(f"{path}: {value!r} doesn't match {schema['pattern']}")
    if "minimum" in schema and isinstance(value, (int, float)) and value < schema["minimum"]:
        errors.append(f"{path}: {value} is below {schema['minimum']}")
    if isinstance(value, dict):
        for key in schema.get("required", []):
            if key not in value:
                errors.append(f"{path}: no {key}")
        props = schema.get("properties", {})
        extra = schema.get("additionalProperties", True)
        names = schema.get("propertyNames")
        for key, v in value.items():
            if names:
                errors += validate(key, names, f"{path}.{key} (name)")
            if key in props:
                errors += validate(v, props[key], f"{path}.{key}")
            elif extra is False:
                errors.append(f"{path}: {key} isn't allowed")
            elif isinstance(extra, dict):
                errors += validate(v, extra, f"{path}.{key}")
    if isinstance(value, list) and "items" in schema:
        for i, v in enumerate(value):
            errors += validate(v, schema["items"], f"{path}[{i}]")
    return errors
