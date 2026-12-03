// Інформаційна система «Автосалон» — точка входу веб-застосунку
const path = require('path');
const express = require('express');
const { prisma } = require('./src/db');
const { entities } = require('./src/entities');
const u = require('./src/util');

const app = express();
app.set('view engine', 'ejs');
app.set('views', path.join(__dirname, 'views'));
app.use(express.urlencoded({ extended: true }));
app.use('/static', express.static(path.join(__dirname, 'public')));
app.use('/vendor/bootstrap', express.static(path.join(__dirname, 'node_modules/bootstrap/dist')));
app.use('/vendor/icons', express.static(path.join(__dirname, 'node_modules/bootstrap-icons/font'), {
  setHeaders: (res) => res.set('Access-Control-Allow-Origin', '*'),
}));

// Flash-повідомлення через cookie (повідомлення після redirect)
app.use((req, res, next) => {
  const m = (req.headers.cookie || '').match(/(?:^|;\s*)flash=([^;]+)/);
  res.locals.flash = [];
  if (m) {
    try { res.locals.flash = JSON.parse(decodeURIComponent(m[1])); } catch { /* ignore */ }
    res.append('Set-Cookie', 'flash=; Path=/; Max-Age=0');
  }
  req.flash = (type, text) => {
    res.append('Set-Cookie', `flash=${encodeURIComponent(JSON.stringify([{ type, text }]))}; Path=/; HttpOnly`);
  };
  res.locals.u = u;
  res.locals.entities = entities;
  res.locals.path = req.path;
  next();
});

app.use(require('./src/media'));
app.use('/', require('./src/routes/site'));

// Адмін-панель: дашборд, CRUD, звіти
app.get('/admin', async (req, res, next) => {
  try {
    const [counts, stock, salesAgg, debt, upcoming, recentSales] = await Promise.all([
      Promise.all(Object.values(entities).map(async (e) => [e.key, await prisma[e.model].count()])),
      prisma.cars.groupBy({ by: ['status'], _count: { _all: true }, _sum: { price: true } }),
      prisma.sales.aggregate({ _count: { _all: true }, _sum: { sale_price: true } }),
      prisma.$queryRaw`SELECT COALESCE(SUM(balance), 0) AS debt FROM v_sale_balance WHERE balance > 0`,
      prisma.test_drives.findMany({
        where: { status: 'заплановано' }, orderBy: { start_time: 'asc' }, take: 5,
        include: { car: { include: { trim: { include: { model: { include: { brand: true } } } } } }, client: true, manager: true },
      }),
      prisma.sales.findMany({
        orderBy: { sale_date: 'desc' }, take: 5,
        include: { car: { include: { trim: { include: { model: { include: { brand: true } } } } } }, client: true },
      }),
    ]);
    res.render('admin/dashboard', {
      counts: Object.fromEntries(counts), stock, salesAgg, debt: debt[0].debt, upcoming, recentSales,
    });
  } catch (err) { next(err); }
});
const reports = require('./src/routes/reports');
app.use('/admin/reports', reports.router);
app.use('/admin', require('./src/routes/crud'));

app.use((req, res) => res.status(404).render('error', { message: 'Сторінку не знайдено' }));
app.use((err, req, res, next) => { // eslint-disable-line no-unused-vars
  console.error(err);
  res.status(500).render('error', { message: u.dbError(err) });
});

const PORT = process.env.PORT || 3000;
app.listen(PORT, () => console.log(`Автосалон: http://localhost:${PORT}`));
