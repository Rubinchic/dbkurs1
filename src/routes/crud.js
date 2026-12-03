// Універсальний CRUD-модуль: створення, перегляд, редагування та видалення
// записів будь-якої сутності з src/entities.js через Prisma ORM.
const express = require('express');
const { prisma } = require('../db');
const { entities } = require('../entities');
const u = require('../util');

const router = express.Router();
const PAGE_SIZE = 15;
// NOT NULL-поля з DEFAULT у БД: якщо значення не вказане — його підставить СУБД
const DB_DEFAULTS = new Set(['arrival_date', 'registration_date', 'sale_date', 'payment_date',
  'reserved_at', 'agreement_date', 'appraisal_date']);

function getEntity(req, res, next) {
  const e = entities[req.params.entity];
  if (!e) return res.status(404).render('error', { message: 'Сутність не знайдена' });
  req.e = e;
  next();
}

// Значення для випадаючих списків зовнішніх ключів
async function loadRefs(e) {
  const refs = {};
  for (const f of e.fields.filter((x) => x.type === 'fk')) {
    const re = entities[f.ref];
    const rows = await prisma[re.model].findMany({ include: re.labelInclude, orderBy: { [re.pk]: 'asc' } });
    refs[f.name] = rows.map((r) => ({ id: r[re.pk], label: re.label(r) }));
  }
  return refs;
}

// Перетворення даних HTML-форми у типізований об'єкт для Prisma
function parseForm(e, body) {
  const data = {};
  const errors = [];
  for (const f of e.fields) {
    if (f.readonly) continue;
    if (f.type === 'bool') { data[f.name] = body[f.name] === 'on'; continue; }
    const raw = (body[f.name] ?? '').toString().trim();
    if (raw === '') {
      if (f.required) errors.push(`Поле «${f.label}» є обов’язковим.`);
      else if (f.default === undefined && !DB_DEFAULTS.has(f.name)) data[f.name] = null;
      continue;
    }
    switch (f.type) {
      case 'int': case 'fk': {
        const n = Number(raw);
        if (!Number.isInteger(n)) errors.push(`Поле «${f.label}» має бути цілим числом.`);
        data[f.name] = n; break;
      }
      case 'decimal':
        if (!/^-?\d+(\.\d+)?$/.test(raw.replace(',', '.'))) errors.push(`Поле «${f.label}» має бути числом.`);
        data[f.name] = raw.replace(',', '.'); break;
      case 'date': data[f.name] = new Date(`${raw}T00:00:00Z`); break;
      case 'datetime': data[f.name] = new Date(`${raw.length === 16 ? raw + ':00' : raw}Z`); break;
      case 'json':
        try { data[f.name] = JSON.parse(raw); } catch { errors.push(`Поле «${f.label}» містить некоректний JSON.`); }
        break;
      case 'enum':
        if (!f.options.includes(raw)) errors.push(`Недопустиме значення поля «${f.label}».`);
        data[f.name] = raw; break;
      default: data[f.name] = raw;
    }
  }
  return { data, errors };
}

// Значення запису для відображення у формі
function toFormValues(e, row) {
  const v = {};
  for (const f of e.fields) {
    const x = row ? row[f.name] : f.default;
    if (x === null || x === undefined) v[f.name] = f.type === 'bool' ? false : '';
    else if (f.type === 'date') v[f.name] = u.isoDate(x);
    else if (f.type === 'datetime') v[f.name] = u.isoDateTime(x);
    else if (f.type === 'json') v[f.name] = typeof x === 'string' ? x : JSON.stringify(x, null, 2);
    else v[f.name] = x.toString();
    if (f.type === 'bool') v[f.name] = x === true || x === 'on';
  }
  return v;
}

// Список з пошуком, фільтрами та пагінацією
router.get('/:entity', getEntity, async (req, res, next) => {
  try {
    const e = req.e;
    const q = (req.query.q || '').trim();
    const page = Math.max(1, parseInt(req.query.page, 10) || 1);
    const where = { AND: [] };
    if (q && e.search.length) {
      where.AND.push({ OR: e.search.map((s) => ({ [s]: { contains: q, mode: 'insensitive' } })) });
    }
    const filters = e.fields.filter((f) => f.filter);
    const active = {};
    for (const f of filters) {
      const val = req.query['f_' + f.name];
      if (val === undefined || val === '') continue;
      active[f.name] = val;
      where.AND.push({ [f.name]: f.type === 'fk' ? Number(val) : val });
    }
    const [total, rows, refs] = await Promise.all([
      prisma[e.model].count({ where }),
      prisma[e.model].findMany({
        where, include: e.include, orderBy: e.orderBy, skip: (page - 1) * PAGE_SIZE, take: PAGE_SIZE,
      }),
      loadRefs({ fields: filters }),
    ]);
    res.render('admin/list', {
      e, rows, total, page, pages: Math.max(1, Math.ceil(total / PAGE_SIZE)), q, filters, active, refs,
    });
  } catch (err) { next(err); }
});

router.get('/:entity/new', getEntity, async (req, res, next) => {
  try {
    res.render('admin/form', { e: req.e, values: toFormValues(req.e, null), refs: await loadRefs(req.e), id: null, errors: [] });
  } catch (err) { next(err); }
});

router.post('/:entity', getEntity, async (req, res, next) => {
  const e = req.e;
  const { data, errors } = parseForm(e, req.body);
  try {
    if (!errors.length) {
      const row = await prisma[e.model].create({ data });
      req.flash('success', `Запис #${row[e.pk]} успішно створено.`);
      return res.redirect(`/admin/${e.key}`);
    }
  } catch (err) { errors.push(u.dbError(err)); }
  try {
    res.status(422).render('admin/form', { e, values: { ...toFormValues(e, null), ...req.body }, refs: await loadRefs(e), id: null, errors });
  } catch (err) { next(err); }
});

router.get('/:entity/:id/edit', getEntity, async (req, res, next) => {
  try {
    const e = req.e;
    const row = await prisma[e.model].findUnique({ where: { [e.pk]: Number(req.params.id) } });
    if (!row) return res.status(404).render('error', { message: 'Запис не знайдено' });
    res.render('admin/form', { e, values: toFormValues(e, row), refs: await loadRefs(e), id: req.params.id, errors: [] });
  } catch (err) { next(err); }
});

router.post('/:entity/:id', getEntity, async (req, res, next) => {
  const e = req.e;
  const { data, errors } = parseForm(e, req.body);
  try {
    if (!errors.length) {
      await prisma[e.model].update({ where: { [e.pk]: Number(req.params.id) }, data });
      req.flash('success', `Запис #${req.params.id} оновлено.`);
      return res.redirect(`/admin/${e.key}`);
    }
  } catch (err) { errors.push(u.dbError(err)); }
  try {
    const row = await prisma[e.model].findUnique({ where: { [e.pk]: Number(req.params.id) } });
    res.status(422).render('admin/form', { e, values: { ...toFormValues(e, row), ...req.body }, refs: await loadRefs(e), id: req.params.id, errors });
  } catch (err) { next(err); }
});

router.post('/:entity/:id/delete', getEntity, async (req, res) => {
  const e = req.e;
  try {
    await prisma[e.model].delete({ where: { [e.pk]: Number(req.params.id) } });
    req.flash('success', `Запис #${req.params.id} видалено.`);
  } catch (err) {
    req.flash('danger', `Не вдалося видалити запис #${req.params.id}: ${u.dbError(err)}`);
  }
  res.redirect(req.get('Referrer') || `/admin/${e.key}`);
});

module.exports = router;
