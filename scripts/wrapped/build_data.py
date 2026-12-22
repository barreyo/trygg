#!/usr/bin/env python3
"""Turns stats.json + config.json (+ last month's state) into data.js for the video.

    python3 -I build_data.py <stats.json> <config.json> <data.js> [--state state/<child>.json] [--next-state out.json]

Every number the video shows is computed here, so the template has no hard-coded
figures. Scenes with no data (no weight readings, no bottles) are left out.
"""
import argparse
import json
import math
from datetime import date, datetime, timedelta
from decimal import ROUND_HALF_UP, Decimal

MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sept', 'Oct', 'Nov', 'Dec']
WORDS = ['ZERO', 'ONE', 'TWO', 'THREE', 'FOUR', 'FIVE', 'SIX', 'SEVEN', 'EIGHT', 'NINE', 'TEN', 'ELEVEN', 'TWELVE']
BIG_MILESTONES = [500, 1000, 1500, 2000, 3000, 4000, 5000]


def fmt_day(d):
    return f"{MON[d.month - 1]} {d.day}"


def r2(x):
    return format(Decimal(str(round(x, 6))).quantize(Decimal('0.01'), ROUND_HALF_UP), 'f')


def r1(x):
    return format(Decimal(str(round(x, 6))).quantize(Decimal('0.1'), ROUND_HALF_UP), 'f')


def round_half_up(x):
    return int(Decimal(str(round(x, 6))).quantize(Decimal('1'), ROUND_HALF_UP))


def round50(x):
    return int(round(x / 50.0)) * 50


def ordinal_label(n):
    return f"{n:,}TH DIAPER"


def hour12(h):
    return f"{h % 12 or 12} {'AM' if h < 12 else 'PM'}"


def months_between(birth, today):
    m = (today.year - birth.year) * 12 + today.month - birth.month
    if today.day < birth.day:
        m -= 1
    return max(m, 0)


def iso(s):
    return datetime.fromisoformat(s)


# ------------------------------------------------------------------ diapers
def diapers_block(stats, birth, now, state, cfg):
    today = now.date()
    dt = stats['diaper_totals'][0]
    total = dt['total']
    first = iso(dt['first_at'])
    days = max(1, round((now - first).total_seconds() / 86400))
    kinds = {r['kind']: r['n'] for r in stats['diaper_by_kind']}
    by_day = {r['day']: r['n'] for r in stats['diaper_by_day']}
    last14 = sum(by_day.get((today - timedelta(days=i)).isoformat(), 0) for i in range(1, 15))
    pace14 = last14 / 14.0

    weeks = stats['diaper_by_week']
    birth_week = birth - timedelta(days=birth.weekday())
    full = []
    for w in weeks:
        ws = date.fromisoformat(w['week'])
        if ws > first.date() and ws + timedelta(days=7) <= today:
            full.append(w)
    block = {
        'total': total, 'days': days, 'perDay': r1(total / (now - first).total_seconds() * 86400),
        'kinds': {'pee': kinds.get('pee', 0), 'mixed': kinds.get('mixed', 0), 'poo': kinds.get('poo', 0)},
    }
    shown = (full or weeks)[-10:]
    block['weekly'] = [[w['pee'], w['mixed'], w['poo']] for w in shown]
    block['weeklyLabels'] = ['W%d' % (((date.fromisoformat(w['week']) - birth_week).days // 7) + 1) for w in shown]
    if len(full) >= 3:
        ppd = [(w['mixed'] + w['poo']) / 7.0 for w in full]
        frm, to = max(ppd), ppd[-1]
        block['pooFrom'], block['pooTo'] = r1(frm), r1(to)
        block['shiftTitle'] = ['The poonami era', 'is over.'] if to <= frm * 0.5 else ['Diapers,', 'week by week']

    big = [n for n in cfg.get('big_milestones', BIG_MILESTONES) if n > total]
    nxt = None
    if big and pace14 > 0:
        n = big[0]
        eta = today + timedelta(days=math.ceil((n - total) / pace14))
        nxt = {'n': n, 'eta': eta.isoformat()}

    report = None
    if state:
        prev_at = iso(state['at'])
        since = (now - prev_at).total_seconds() / 86400
        if since >= 7:
            rows = []
            ms = {r['n']: iso(r['local_at']) for r in stats['diaper_milestones']}
            pm = state.get('milestone')
            if pm:
                eta = date.fromisoformat(pm['eta'])
                actual = ms.get(pm['n'])
                if actual:
                    diff = (actual.date() - eta).days
                    if abs(diff) <= 1:
                        verdict, hit = 'Nailed it', True
                    elif abs(diff) <= 3:
                        verdict, hit = 'Close', True
                    else:
                        verdict, hit = f"{abs(diff)} days {'early' if diff < 0 else 'late'}", False
                    act = fmt_day(actual.date())
                else:
                    act, verdict, hit = 'Not yet', 'Still going', False
                rows.append([ordinal_label(pm['n']), fmt_day(eta), act, verdict, hit])
            act_pace = (total - state['total']) / since
            ratio = act_pace / state['pace'] if state.get('pace') else 1
            if 0.9 <= ratio <= 1.1:
                verdict, hit = 'On track', True
            else:
                verdict, hit = ('Slowed down', False) if ratio < 0.9 else ('Speeding up', False)
            rows.append(['DAILY PACE', f"{r1(state['pace'])} a day", f"{r1(act_pace)} a day", verdict, hit])
            act_year = round50(pace14 * 365)  # forward-looking, so it uses the recent pace
            py = state.get('year_total')
            if py:
                r = act_year / py
                verdict, hit = ('On track', True) if 0.95 <= r <= 1.05 else (('Revised down', False) if r < 0.95 else ('Revised up', False))
                rows.append(['FIRST YEAR', f"{py:,}", f"~{act_year:,}", verdict, hit])
            report = {'rows': rows}
            if nxt:
                report['footer'] = f"Next up: diaper #{nxt['n']:,}, around {fmt_day(date.fromisoformat(nxt['eta']))}"
    if report:
        block['report'] = report
    return block, pace14, nxt


# ------------------------------------------------------------------- weight
def weight_block(stats, birth, now, cfg):
    pts = [(date.fromisoformat(r['day']), r['weight_g'] / 1000.0) for r in stats['growth'] if r.get('weight_g')]
    if len(pts) < 3:
        return None, None
    origin = pts[0][0]
    series = [[(d - origin).days, kg] for d, kg in pts]
    last_d, last_kg = series[-1]
    first_kg = series[0][1]
    gain = last_kg - first_kg
    oz = last_kg * 35.27396
    lb, ozr = int(oz // 16), round_half_up(oz % 16)
    if ozr == 16:
        lb, ozr = lb + 1, 0
    marks = [{'d': 0, 'kg': first_kg, 'text': ('Birth ' if (origin - birth).days <= 1 else 'First ') + r2(first_kg), 'kind': 'start'}]
    early = [s for s in series[1:] if s[0] <= 14]
    nadir = min(early, key=lambda s: s[1]) if early else None
    regain = None
    if nadir and nadir[1] < first_kg * 0.99:
        marks.append({'d': nadir[0], 'kg': nadir[1], 'text': f"Day {nadir[0]}: {r2(nadir[1])}", 'kind': 'nadir'})
        after = [s for s in series if s[0] > nadir[0] and s[1] >= first_kg]
        if after:
            regain = after[0][0]
    k = 1
    while 30 * k <= last_d - 10:
        near = min(series, key=lambda s: abs(s[0] - 30 * k))
        if abs(near[0] - 30 * k) <= 5:
            marks.append({'d': near[0], 'kg': near[1], 'text': f"{k} month{'s' if k > 1 else ''}: {r2(near[1])}", 'kind': 'month'})
        k += 1
    marks.append({'d': last_d, 'kg': last_kg, 'text': f"{r2(last_kg)} kg", 'kind': 'now'})

    ref = min((s for s in series[:-1]), key=lambda s: abs(s[0] - (last_d - 30)))
    recent = None
    if abs(ref[0] - (last_d - 30)) <= 6 and last_d - ref[0] >= 20:
        g = last_kg - ref[1]
        per_day = g * 1000.0 / (last_d - ref[0])
        recent = {'text': f"+{r2(g)} kg in the last month", 'perDay': int(round(per_day / 5.0)) * 5,
                  'refKg': r2(ref[1]), 'refDay': ref[0], 'delta': f"+{r2(g)} kg"}
    kmin = math.floor((min(s[1] for s in series) - 0.2) * 2) / 2
    kmax = math.ceil((max(s[1] for s in series) + 0.2) * 2) / 2
    xl = [[0, fmt_day(origin), 'left']]
    for k in range(1, 12):
        d = 30 * k
        if 0.22 * last_d < d < 0.78 * last_d:
            xl.append([d, fmt_day(origin + timedelta(days=d)), 'center'])
    xl.append([last_d, fmt_day(origin + timedelta(days=last_d)), 'right'])
    return {
        'series': series, 'lastDay': last_d, 'now': r2(last_kg), 'start': r2(first_kg),
        'startLabel': 'Birth' if (origin - birth).days <= 1 else 'First reading',
        'lbOz': f"{lb} lb {ozr} oz", 'gain': f"+{r2(gain)} kg (+{round_half_up(gain / first_kg * 100)}%)",
        'marks': marks, 'recent': recent, 'regainDay': regain, 'kmin': kmin, 'kmax': kmax, 'xlabels': xl,
        'nowValue': last_kg, 'startValue': first_kg,
        'asOf': (lambda d: fmt_day(d) if (now.date() - d).days > 3 else None)(origin + timedelta(days=last_d)),
    }, (ref if recent else None)


# ------------------------------------------------------------------ feeding
def feeding_block(stats, birth, now):
    bt = stats['bottle_totals'][0]
    if not bt['feeds'] or bt['feeds'] < 20:
        return None
    first = iso(bt['first_at'])
    days = max(1, round((now - first).total_seconds() / 86400))
    liters = float(bt['total_ml']) / 1000.0
    today = now.date()
    allw = stats['bottle_by_week']
    fullw = [w for w in allw if date.fromisoformat(w['week']) > first.date() and date.fromisoformat(w['week']) + timedelta(days=7) <= today]
    weeks = (fullw if len(fullw) >= 3 else allw)[-10:]
    avg = [float(w['avg_ml']) for w in weeks]
    birth_week = birth - timedelta(days=birth.weekday())
    labels = ['W%d' % (((date.fromisoformat(w['week']) - birth_week).days // 7) + 1) for w in weeks]
    oz = lambda ml: (lambda s: s[:-2] if s.endswith('.0') else s)(r1(ml / 29.5735))
    rows = [[str(round_half_up(bt['feeds'] / days)), 'bottles a day, on average']]
    if stats['bottle_biggest_day']:
        b = stats['bottle_biggest_day'][0]
        rows.append([f"{int(float(b['ml']))} ml", f"biggest day: {b['feeds']} bottles on {fmt_day(date.fromisoformat(b['day']))}"])
    if stats['bottle_by_hour']:
        h = max(stats['bottle_by_hour'], key=lambda r: r['n'])
        rows.append([hour12(h['hour']), f"her favorite hour, {h['n']} bottles"])
    bs = stats['breast_totals'][0]
    if bs.get('sessions'):
        rows.append([str(bs['sessions']), f"breastfeeding sessions, {round_half_up(float(bs['avg_min']))} min each"])
    vd = stats['vitamin_d_drops'][0]['n']
    if vd:
        rows.append([str(vd), 'vitamin D drops logged'])
    return {
        'liters': r1(liters), 'litersValue': liters, 'bottles': bt['feeds'], 'days': days,
        'gallons': round_half_up(liters / 3.78541), 'weekly': [round_half_up(a) for a in avg], 'weeklyLabels': labels,
        'from': round_half_up(avg[0]), 'to': round_half_up(avg[-1]),
        'fromOz': oz(avg[0]), 'toOz': oz(avg[-1]), 'rows': rows[:4],
    }


# --------------------------------------------------------------------- main
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('stats')
    ap.add_argument('config')
    ap.add_argument('out')
    ap.add_argument('--state')
    ap.add_argument('--next-state')
    a = ap.parse_args()
    stats = json.load(open(a.stats))
    cfg = json.load(open(a.config))
    state = None
    if a.state:
        try:
            state = json.load(open(a.state))
        except FileNotFoundError:
            state = None

    child = stats['child']['name']
    birth = date.fromisoformat(stats['child']['birth_date'])
    now = iso(stats['now_local'])
    today = now.date()
    m = months_between(birth, today)
    age_title = cfg.get('age_title') or (f"{m} month{'s' if m != 1 else ''}")
    word = WORDS[m] if m < len(WORDS) else str(m)
    eyebrow = (cfg.get('eyebrow') or f"{word} MONTH{'S' if m != 1 else ''} OLD TODAY") + f" · {MON[today.month - 1].upper()} {today.day}, {today.year}"

    diapers, pace14, nxt = diapers_block(stats, birth, now, state, cfg)
    weight, ref = weight_block(stats, birth, now, cfg)
    feeding = feeding_block(stats, birth, now)

    ph = cfg.get('photos', {})
    photos = {'intro': ph.get('intro'), 'outro': ph.get('outro', []), 'interludes': ph.get('interludes', [])}
    cmp_cfg = ph.get('compare')
    if cmp_cfg and weight and weight['recent']:
        photos['compare'] = {
            'left': {'photo': cmp_cfg['left']['photo'], 'label': cmp_cfg['left']['label'], 'kg': weight['recent']['refKg']},
            'right': {'photo': cmp_cfg['right']['photo'], 'label': cmp_cfg['right']['label'], 'kg': weight['now']},
            'delta': weight['recent']['delta'], 'period': 'in one month',
        }
    photo_names = sorted({n for n in [photos['intro']] + photos['outro'] + [i['photo'] for i in photos['interludes']] +
                          [photos.get('compare', {}).get(s, {}).get('photo') for s in ('left', 'right')] if n})

    hide = set(cfg.get('hide', []))
    order = ['intro']
    if 'diapers' not in hide:
        order.append('diapers')
        if diapers.get('report'):
            order.append('report')
        if 'pooFrom' in diapers:
            order.append('shift')
    if weight:
        order += ['weightHero', 'weightChart']
        if 'compare' in photos:
            order.append('compare')
    if feeding:
        order += ['feedHero', 'feedChart', 'feedFun']
    order.append('outro')
    for i, it in enumerate(photos['interludes']):
        after = it.get('after')
        pos = order.index(after) + 1 if after in order else len(order) - 1
        order.insert(pos, f"i:{i}")

    data = {
        'child': child, 'ageTitle': age_title, 'eyebrow': eyebrow,
        'order': order, 'photoNames': photo_names, 'photos': photos,
        'diapers': diapers, 'weight': weight, 'feeding': feeding,
    }
    if 'diapers' in hide:
        del data['diapers']  # nothing about diapers reaches the video
    with open(a.out, 'w') as f:
        f.write('window.DATA = ' + json.dumps(data, indent=1) + ';\n')

    if a.next_state:
        new = {
            'at': stats['now_local'], 'total': diapers['total'], 'pace': round(pace14, 2),
            'year_total': round50(pace14 * 365), 'milestone': nxt,
            'weight_kg': weight['nowValue'] if weight else None,
        }
        json.dump(new, open(a.next_state, 'w'), indent=1)
    print(f"scenes: {', '.join(order)}")


if __name__ == '__main__':
    main()
