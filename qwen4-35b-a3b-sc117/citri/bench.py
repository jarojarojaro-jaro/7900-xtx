#!/usr/bin/env python3
"""The short tasks from the README. usage: bench.py PORT [TEMPERATURE]   (decode = server-side tok/s after the first token)"""
import json, sys, time
from urllib.request import Request, urlopen
port, temp = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 0.0
LRU = open(__file__.replace('bench.py', 'edit.py')).read()
TASKS = [
 ('pl', 'Napisz opowiadanie (około 400 słów) o starym latarniku i sygnale z zatopionego okrętu.'),
 ('pl', 'Wyjaśnij prostym językiem, jak działa kredyt hipoteczny ze stałą i zmienną stopą i kiedy który się opłaca.'),
 ('pl', 'Napisz uprzejmego maila do klienta, że remont łazienki opóźni się o dwa tygodnie, z powodami i nowym planem.'),
 ('en', 'Write a story (about 400 words) about an old lighthouse keeper and a signal from a sunken ship.'),
 ('en', 'Explain how a B-tree index works in a relational database: node layout, search, insertion with splits, deletion.'),
 ('en', 'Explain in plain language how fixed and variable rate mortgages work and when each one makes sense.'),
 ('python', 'Write a complete Python module implementing a thread-safe LRU cache with TTL expiry, type hints and pytest tests.'),
 ('python', 'Write a Python script that reads a CSV of transactions, groups them by month and category and prints an aligned table. No pandas.'),
 ('rust', 'Write a Rust interval set with insert, remove and merge, using only the standard library, with unit tests.'),
 ('java', 'Write a Java class that aggregates log lines into per-minute counters by level, thread-safe, standard library only.'),
 ('json', 'Return a JSON array of 15 fictional employees with fields id, name, email, department, salary, start_date.'),
 ('json', 'Return only a JSON object: an OpenAPI 3 schema for a small todo API with list, create, update and delete.'),
 ('edit', 'Return this whole file unchanged except: rename the class to FastCache and add a clear() method.\n```python\n' + LRU + '\n```'),

]
total = {}
for i, (kind, prompt) in enumerate([('warm-up', 'Say hello in one sentence.')] * 2 + TASKS):
    body = dict(messages=[dict(role='user', content=prompt)], max_tokens=700 if kind == 'edit' else 400, temperature=temp, top_p=.95, top_k=20,
                seed=1, reasoning_effort='none')
    t = time.monotonic()
    r = json.load(urlopen(Request(f'http://127.0.0.1:{port}/v1/chat/completions', json.dumps(body).encode(), {'Content-Type': 'application/json'}), timeout=600))
    n, rate = r['usage']['completion_tokens'], r['timings']['predicted_per_second']
    print(f'{kind:8} {n:4} tokens  decode {rate:6.1f} tok/s  request {time.monotonic() - t:5.2f} s', flush=True)
    a = total.setdefault(kind, [0, 0.0]); a[0] += n; a[1] += n / rate
print('\n' + '\n'.join(f'{k:8} {n / s:6.1f} tok/s' for k, (n, s) in total.items() if k != 'warm-up'))
