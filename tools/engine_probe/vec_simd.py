"""Pinned vec.h branch chain shared by the compiler witnesses."""
import re

VEC_SHA256 = "6afaaa70b626987e15dc37594e434a0cec28437b02391e8f72367239654ec768"
EXP_CONDITIONS = (
    "defined(__ARM_FEATURE_SVE) && defined(__aarch64__)",
    "defined(__ARM_NEON) && defined(__aarch64__)",
    "defined(__AVX512F__) && defined(__AVX512DQ__)",
    "defined(__AVX2__) && defined(__FMA__)",
    "defined(__SSE2__)",
    "defined(__VXE__) || defined(__VXE2__)",
    "defined(__riscv_v)",
)
MACRO_NAMES = tuple(sorted(set(re.findall(r"defined\((\w+)\)", " ".join(EXP_CONDITIONS)))))


class CaptureError(ValueError):
    """A bounded, path-free reason that is safe to report in CI."""


def fail(message):
    raise CaptureError(message)


def conditions(source):
    """Validate the enclosing vec.h branch chain for the SSE2 definition."""
    lines = source.splitlines()
    starts = [i for i, line in enumerate(lines) if re.search(
        r"\binline\s+static\s+__m128\s+ggml_v_expf\s*\(\s*__m128\s+x\s*\)", line)]
    if len(starts) != 1:
        fail("ggml_v_expf definition missing or ambiguous")

    # Keep the complete nesting tree: conditions inside an implementation are
    # not siblings of the architecture-selection chain.
    stack, groups, active = [], [], None
    signature = starts[0]
    for index, line in enumerate(lines):
        match = re.match(r"\s*#\s*(if|ifdef|ifndef|elif|else|endif)\b\s*(.*?)\s*$", line)
        if not match:
            if index == signature:
                active = [(group, group["current"]) for group in stack]
            continue
        directive, expression = match.groups()
        expression = expression.split("//", 1)[0].strip()
        if directive in ("if", "ifdef", "ifndef"):
            group = {"conditions": [expression], "current": expression, "end": None}
            groups.append(group)
            stack.append(group)
        elif directive in ("elif", "else"):
            if not stack:
                fail("unbalanced vec.h conditional")
            group = stack[-1]
            if directive == "elif":
                group["conditions"].append(expression)
                group["current"] = expression
            else:
                group["current"] = None
        elif directive == "endif":
            if not stack:
                fail("unbalanced vec.h conditional")
            group = stack.pop()
            group["end"] = index
    if stack:
        fail("unbalanced vec.h conditional")
    if active is None:
        fail("ggml_v_expf definition is not on a preprocessor branch")

    candidates = [group for group, condition in active
                  if condition == "defined(__SSE2__)"
                  and tuple(group["conditions"]) == EXP_CONDITIONS
                  and group["end"] is not None]
    if len(candidates) != 1:
        fail("pinned ggml_v_expf branch chain mismatch")
    return list(candidates[0]["conditions"])


def evaluate(expr, macros):
    """Evaluate only known branch expressions; no general expression execution."""
    expr = " ".join(expr.split())
    tests = {
        EXP_CONDITIONS[0]: lambda m: {"__ARM_FEATURE_SVE", "__aarch64__"} <= m,
        EXP_CONDITIONS[1]: lambda m: {"__ARM_NEON", "__aarch64__"} <= m,
        EXP_CONDITIONS[2]: lambda m: {"__AVX512F__", "__AVX512DQ__"} <= m,
        EXP_CONDITIONS[3]: lambda m: {"__AVX2__", "__FMA__"} <= m,
        EXP_CONDITIONS[4]: lambda m: "__SSE2__" in m,
        EXP_CONDITIONS[5]: lambda m: bool({"__VXE__", "__VXE2__"} & m),
        EXP_CONDITIONS[6]: lambda m: "__riscv_v" in m,
    }
    if expr not in tests:
        fail("unsupported vec.h condition")
    return tests[expr](set(macros))


def branch_name(expr):
    names = dict(zip(EXP_CONDITIONS, ("arm_sve", "arm_neon", "avx512", "avx2", "sse2", "vxe", "riscv_v")))
    if expr is None: return "none"
    if expr not in names: fail("unknown ggml_v_expf branch")
    return names[expr]


def selected_branch(ordered, macros):
    return branch_name(next((expr for expr in ordered if evaluate(expr, macros)), None))
