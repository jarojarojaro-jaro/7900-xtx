"""Separate streamed reasoning from visible text. No private reasoning is recorded."""
import hashlib
import json
import time
import urllib.request

import os


def tokenize_via_server(base, text):
    body = json.dumps(dict(content=text, add_special=False)).encode()
    req = urllib.request.Request(base + '/tokenize', body, {'Content-Type':'application/json'})
    with urllib.request.urlopen(req, timeout=15) as response:
        return json.load(response)['tokens']


def measure(base, effort, limit, label, prompt):
    body = dict(model='muse-glimmer-1.5-30b', messages=[dict(role='user', content=prompt)], temperature=0, seed=1,
                stream=True, stream_options={'include_usage': True}, max_tokens=limit,
                cache_prompt=False, chat_template_kwargs={'enable_thinking': False})
    if effort != 'default':
        body['chat_template_kwargs']['reasoning_effort'] = effort
    req = urllib.request.Request(base + '/v1/chat/completions', json.dumps(body).encode(),
                                 {'Content-Type': 'application/json'})
    start = time.monotonic()
    stamps = []
    pieces = []
    hidden_chars = 0
    usage = None
    finish = None
    with urllib.request.urlopen(req, timeout=100) as response:
        for line in response:
            if not line.startswith(b'data:') or line[5:].strip() == b'[DONE]':
                continue
            msg = json.loads(line[5:])
            usage = msg.get('usage') or usage
            for choice in msg.get('choices', []):
                finish = choice.get('finish_reason') or finish
                delta = choice.get('delta') or {}
                hidden_chars += len(delta.get('reasoning_content') or '')
                if delta.get('content'):
                    stamps.append(time.monotonic())
                    pieces.append(delta['content'])
    wall = time.monotonic() - start
    text = ''.join(pieces)
    tokens = tokenize_via_server(base, text) if text else []
    if tokens is None or not usage:
        raise ValueError('missing tokenizer or usage')
    rate = None
    if len(stamps) > 1:
        first = tokenize_via_server(base, pieces[0])
        rate = round((len(tokens)-len(first))/(stamps[-1]-stamps[0]), 2)
    print(json.dumps(dict(label=label, effort=effort, limit=limit, total=usage['completion_tokens'],
                          finish=finish, prompt_tokens=usage['prompt_tokens'], reasoning_chars=hidden_chars, visible=len(tokens),
                          first_s=round(stamps[0]-start, 3) if stamps else None, wall=round(wall, 3),
                          visible_tps=rate, effective_tps=round(len(tokens)/wall, 2),
                          md5=hashlib.md5(text.encode()).hexdigest(), sample=text[:65])), flush=True)
    return text, finish, usage['prompt_tokens']


base = 'http://127.0.0.1:' + os.getenv('PORT', '8080')
with urllib.request.urlopen(base + '/props', timeout=10) as response:
    ctx = json.load(response)['default_generation_settings']['n_ctx']
    if ctx != 500000:
        raise SystemExit(f'Expected 500000, got {ctx}')
measure(base, 'default', 32, 'warm', 'What is 17 times 23?')
for label, text in [
    ("code", "Write a complete Python module implementing a thread-safe LRU cache with TTL expiry, type hints and pytest tests."),
    ('en', 'Write a story (about 400 words) about an old lighthouse keeper and a signal from a sunken ship.'),
    ("tech", "Explain how a B-tree index works in a relational database: node layout, search, insertion with splits, deletion."),
]:
    _, finish, _ = measure(base, 'low', 8192, label, text)
    if finish != 'stop':
        raise SystemExit(f'Incomplete answer: {label}: {finish}')
