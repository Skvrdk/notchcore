#!/usr/bin/env python3
"""Every Russian string in Sources needs an English one in Resources/en.lproj. Prints those without, and translations nobody uses."""
import glob, os, re, sys
os.chdir(os.path.dirname(os.path.abspath(__file__)))

def literals(text):
    """The string literals outside comments, with each interpolation written as %@."""
    i, out = 0, []
    while i < len(text):
        if text.startswith('//', i): i = text.find('\n', i) % (len(text) + 1); continue
        if text.startswith('"""', i): i = text.index('"""', i + 3) + 3; continue
        if text[i] != '"': i += 1; continue
        i += 1; found = ''
        while text[i] != '"':
            if text.startswith('\\(', i):
                start, depth, i = i + 2, 1, i + 2
                while depth: depth += {'(': 1, ')': -1}.get(text[i], 0); i += 1
                out += literals(text[start:i - 1]); found += '%@'
            elif text[i] == '\\': found += text[i:i + 2]; i += 2
            else: found += text[i]; i += 1
        i += 1; out.append(found)
    return out

def plain(key): return key.replace('%lld', '%@')

used = {s for f in glob.glob('Sources/*.swift') if not f.endswith('main.swift') for s in literals(open(f).read()) if re.search('[А-Яа-яЁё]', s)} - {'Русский', 'Язык · Language'}
used |= {'Настройки Notchcore'}  # the window's title in main.swift; the rest there is tests
pairs = dict(re.findall(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$', open('Resources/en.lproj/Localizable.strings').read(), re.M)) if os.path.exists('Resources/en.lproj/Localizable.strings') else {}
known = {plain(k) for k in pairs}
wrong = [f'no translation: {s}' for s in sorted(used - known)] + [f'not used: {s}' for s in sorted(known - used)]
wrong += [f'still Russian: {k}' for k, v in pairs.items() if re.search('[А-Яа-яЁё]', v)] + [f'other placeholders: {k}' for k, v in pairs.items() if sorted(re.findall(r'%(?:@|lld|\.1f)', k)) != sorted(re.findall(r'%(?:@|lld|\.1f)', v))]
print('\n'.join(wrong)); sys.exit(bool(wrong))
