"""Normalize safe thin-archive references to build-relative object paths."""
import re

_MEMBER = re.compile(r'[A-Za-z0-9][A-Za-z0-9_.+-]*\.o\Z')
_PATH_PART = re.compile(r'[A-Za-z0-9_.+-]+\Z')
_MAX_PATH_LEN = 512


def is_build_member_path(value):
    """Return whether value is a canonical, build-relative object path."""
    if (not isinstance(value, str) or not value or len(value) > _MAX_PATH_LEN
            or '\\' in value or value.startswith('/') or re.match(r'^[A-Za-z]:', value)):
        return False
    parts = value.split('/')
    return (len(parts) > 1 and all(part not in ('', '.', '..') and _PATH_PART.fullmatch(part)
                                   for part in parts)
            and _MEMBER.fullmatch(parts[-1]) is not None)


def normalize_member_path(member, archive_path):
    """Resolve a thin member relative to its archive, without escaping build root.

    archive_path is a canonical build-relative archive path. A leading sequence
    of parent components may not escape the build root; later parent components
    are rejected. The caller must still reject symlinks and verify the exact
    Ninja object.
    """
    if (not isinstance(archive_path, str) or not archive_path.endswith('.a')
            or not archive_path or len(archive_path) > _MAX_PATH_LEN
            or '\\' in archive_path or archive_path.startswith('/')
            or re.match(r'^[A-Za-z]:', archive_path)):
        raise ValueError('invalid archive path')
    archive_parts = archive_path.split('/')
    if any(part in ('', '.', '..') or not _PATH_PART.fullmatch(part) for part in archive_parts):
        raise ValueError('invalid archive path')
    if (not isinstance(member, str) or not member or len(member) > _MAX_PATH_LEN
            or '\\' in member or member.startswith('/') or re.match(r'^[A-Za-z]:', member)):
        raise ValueError('invalid thin member path')
    parts = member.split('/')
    if any(part in ('', '.') for part in parts):
        raise ValueError('invalid thin member path')
    stack = archive_parts[:-1]
    leading_parent = True
    for part in parts:
        if part == '..':
            if not leading_parent or not stack:
                raise ValueError('thin member escapes build root')
            stack.pop()
        elif _PATH_PART.fullmatch(part):
            leading_parent = False
            stack.append(part)
        else:
            raise ValueError('invalid thin member path')
    normalized = '/'.join(stack)
    if not is_build_member_path(normalized):
        raise ValueError('invalid normalized thin member path')
    return normalized
