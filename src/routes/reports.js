// Інформаційно-пошукові запити (звіти) з фільтрацією, агрегацією та зведеними таблицями.
// Запити побудовані засобами Prisma ORM: findMany / aggregate / groupBy,
// а для складних аналітичних вибірок — параметризований $queryRaw.
const express = require('express');
const { prisma, Prisma } = require('../db');
const { ENUMS, carInclude } = require('../entities');
const u = require('../util');

const router = express.Router();

const n = (v) => (v === null || v === undefined ? 0 : Number(v));
const dateOrNull = (s, end) => (s ? new Date(`${s}T${end ? '23:59:59' : '00:00:00'}Z`) : null);
const opts = (arr) => arr.map((x) => ({ value: x, label: x }));

async function brandOptions() {
  const rows = await prisma.brands.findMany({ orderBy: { brand_name: 'asc' } });
  return rows.map((b) => ({ value: String(b.brand_id), label: b.brand_name }));
}
async function managerOptions() {
  const rows = await prisma.managers.findMany({ orderBy: { last_name: 'asc' } });
  return rows.map((m) => ({ value: String(m.manager_id), label: u.shortName(m) }));
}

const reports = {
  // 1. Продажі з фільтрами за періодом, менеджером, маркою, способом оплати і статусом
  sales: {
    title: 'Звіт по продажах',
    icon: 'receipt',
    description: 'Договори купівлі-продажу за період з розрахунком маржі. Фільтрація за менеджером, маркою, способом оплати та статусом договору; підсумки — агрегатні функції ORM (COUNT, SUM, AVG).',
    async filters(q) {
      return [
        { name: 'from', label: 'Дата з', type: 'date' },
        { name: 'to', label: 'Дата по', type: 'date' },
        { name: 'manager', label: 'Менеджер', type: 'select', options: await managerOptions() },
        { name: 'brand', label: 'Марка', type: 'select', options: await brandOptions() },
        { name: 'payment', label: 'Спосіб оплати', type: 'select', options: opts(ENUMS.paymentType) },
        { name: 'status', label: 'Статус', type: 'select', options: opts(ENUMS.saleStatus) },
      ];
    },
    async run(q) {
      const where = {
        sale_date: { gte: dateOrNull(q.from) ?? undefined, lte: dateOrNull(q.to, true) ?? undefined },
        manager_id: q.manager ? Number(q.manager) : undefined,
        payment_type: q.payment || undefined,
        status: q.status || undefined,
        car: q.brand ? { trim: { model: { brand_id: Number(q.brand) } } } : undefined,
      };
      const [rows, agg] = await Promise.all([
        prisma.sales.findMany({
          where, orderBy: { sale_date: 'asc' },
          include: { car: { include: carInclude }, client: true, manager: true },
        }),
        prisma.sales.aggregate({
          where, _count: { _all: true }, _sum: { list_price: true, discount_amount: true, sale_price: true }, _avg: { sale_price: true },
        }),
      ]);
      const margin = rows.reduce((s, r) => s + n(r.sale_price) - n(r.car.purchase_price), 0);
      return {
        totals: [
          { label: 'Договорів', value: agg._count._all },
          { label: 'Виручка', value: u.money(agg._sum.sale_price) },
          { label: 'Надано знижок', value: u.money(agg._sum.discount_amount) },
          { label: 'Середній чек', value: u.money(agg._avg.sale_price) },
          { label: 'Валова маржа', value: u.money(margin) },
        ],
        columns: ['Договір', 'Дата', 'Автомобіль', 'Клієнт', 'Менеджер', 'Оплата', 'Прайс', 'Знижка', 'Сума', 'Маржа', 'Статус'],
        align: [0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0],
        rows: rows.map((r) => [
          `<b>${r.contract_number}</b>`, u.date(r.sale_date), u.esc(u.carName(r.car)), u.esc(u.shortName(r.client)),
          u.esc(u.shortName(r.manager)), r.payment_type, u.money(r.list_price), u.money(r.discount_amount),
          u.money(r.sale_price), u.money(n(r.sale_price) - n(r.car.purchase_price)), u.badge(r.status),
        ]),
      };
    },
  },

  // 2. Ефективність менеджерів (groupBy)
  managers: {
    title: 'Ефективність менеджерів',
    icon: 'person-lines-fill',
    description: 'Групування продажів за менеджером (GROUP BY) за обраний період: кількість угод, виручка, середній чек та нарахована комісія.',
    async filters() {
      return [
        { name: 'from', label: 'Дата з', type: 'date' },
        { name: 'to', label: 'Дата по', type: 'date' },
        { name: 'active', label: 'Лише працюючі', type: 'select', options: [{ value: '1', label: 'так' }] },
      ];
    },
    async run(q) {
      const groups = await prisma.sales.groupBy({
        by: ['manager_id'],
        where: { sale_date: { gte: dateOrNull(q.from) ?? undefined, lte: dateOrNull(q.to, true) ?? undefined } },
        _count: { _all: true }, _sum: { sale_price: true, discount_amount: true }, _avg: { sale_price: true },
      });
      const managers = await prisma.managers.findMany({
        where: q.active ? { fire_date: null } : undefined, orderBy: { manager_id: 'asc' },
      });
      const data = managers.map((m) => {
        const g = groups.find((x) => x.manager_id === m.manager_id);
        const revenue = n(g?._sum.sale_price);
        return { m, count: g?._count._all || 0, revenue, avg: n(g?._avg.sale_price), disc: n(g?._sum.discount_amount), commission: (revenue * n(m.commission_rate)) / 100 };
      }).sort((a, b) => b.revenue - a.revenue);
      return {
        totals: [
          { label: 'Менеджерів', value: data.length },
          { label: 'Угод', value: data.reduce((s, d) => s + d.count, 0) },
          { label: 'Виручка', value: u.money(data.reduce((s, d) => s + d.revenue, 0)) },
          { label: 'Комісійні', value: u.money(data.reduce((s, d) => s + d.commission, 0)) },
        ],
        columns: ['Менеджер', 'Посада', 'Угод', 'Виручка', 'Середній чек', 'Знижки', 'Ставка', 'Комісія'],
        align: [0, 0, 1, 1, 1, 1, 1, 1],
        rows: data.map((d) => [
          u.esc(u.shortName(d.m)) + (d.m.fire_date ? ' <span class="badge text-bg-secondary">звільнений</span>' : ''),
          d.m.job_title, d.count, u.money(d.revenue), u.money(d.avg), u.money(d.disc), `${d.m.commission_rate}%`, u.money(d.commission),
        ]),
        chart: { labels: data.map((d) => u.shortName(d.m)), values: data.map((d) => d.revenue), money: true, title: 'Виручка за менеджерами' },
      };
    },
  },

  // 3. Склад: залишки, термін експозиції, потенційна маржа
  stock: {
    title: 'Залишки на складі',
    icon: 'boxes',
    description: 'Автомобілі в наявності та в резерві: скільки днів авто очікує продажу, собівартість, ціна та потенційна маржа. Розширений пошук за маркою, станом, паливом і терміном експозиції.',
    async filters() {
      return [
        { name: 'brand', label: 'Марка', type: 'select', options: await brandOptions() },
        { name: 'condition', label: 'Стан', type: 'select', options: opts(ENUMS.condition) },
        { name: 'fuel', label: 'Паливо', type: 'select', options: opts(ENUMS.fuel) },
        { name: 'status', label: 'Статус', type: 'select', options: opts(['в наявності', 'резерв']) },
        { name: 'days', label: 'На складі від, днів', type: 'number' },
      ];
    },
    async run(q) {
      const today = new Date(new Date().toISOString().slice(0, 10) + 'T00:00:00Z');
      const days = parseInt(q.days, 10);
      const rows = await prisma.cars.findMany({
        where: {
          status: q.status ? q.status : { in: ['в наявності', 'резерв'] },
          car_condition: q.condition || undefined,
          arrival_date: Number.isFinite(days) ? { lte: new Date(today - days * 86400000) } : undefined,
          trim: {
            fuel_type: q.fuel || undefined,
            model: q.brand ? { brand_id: Number(q.brand) } : undefined,
          },
        },
        include: { ...carInclude, color: true },
        orderBy: { arrival_date: 'asc' },
      });
      const sum = (f) => rows.reduce((s, r) => s + n(r[f]), 0);
      const ageOf = (r) => Math.round((today - new Date(r.arrival_date)) / 86400000);
      return {
        totals: [
          { label: 'Авто', value: rows.length },
          { label: 'Вартість за цінами продажу', value: u.money(sum('price')) },
          { label: 'Собівартість', value: u.money(sum('purchase_price')) },
          { label: 'Потенційна маржа', value: u.money(sum('price') - sum('purchase_price')) },
          { label: 'Середній термін', value: rows.length ? Math.round(rows.reduce((s, r) => s + ageOf(r), 0) / rows.length) + ' дн.' : '—' },
        ],
        columns: ['ID', 'Автомобіль', 'Рік', 'Стан', 'Колір', 'Надійшло', 'Днів', 'Собівартість', 'Ціна', 'Маржа', 'Статус'],
        align: [0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 0],
        rows: rows.map((r) => {
          const age = ageOf(r);
          return [
            r.car_id, `<a href="/cars/${r.car_id}">${u.esc(u.carName(r))}</a>`, r.manufacture_year, r.car_condition, u.esc(r.color.color_name),
            u.date(r.arrival_date), age > 180 ? `<b class="text-danger">${age}</b>` : age, u.money(r.purchase_price),
            u.money(r.price), u.money(n(r.price) - n(r.purchase_price)), u.badge(r.status),
          ];
        }),
      };
    },
  },

  // 4. Виручка, знижки та маржа за марками ($queryRaw з параметрами)
  brands: {
    title: 'Виручка та маржа за марками',
    icon: 'bar-chart',
    description: 'Агрегація продажів за марками автомобілів (JOIN 4 таблиць + GROUP BY). Параметризований запит Prisma $queryRaw із фільтром за періодом і типом стану авто.',
    async filters() {
      return [
        { name: 'from', label: 'Дата з', type: 'date' },
        { name: 'to', label: 'Дата по', type: 'date' },
        { name: 'condition', label: 'Стан авто', type: 'select', options: opts(ENUMS.condition) },
      ];
    },
    async run(q) {
      const from = q.from || '1900-01-01';
      const to = q.to || '2999-12-31';
      const cond = q.condition || null;
      const rows = await prisma.$queryRaw`
        SELECT b.brand_name,
               COUNT(*)::int                          AS sales,
               SUM(s.sale_price)                      AS revenue,
               SUM(s.discount_amount)                 AS discounts,
               SUM(s.sale_price - c.purchase_price)   AS margin,
               ROUND(AVG(s.sale_price), 2)            AS avg_check
        FROM sales s
        JOIN cars c       ON c.car_id = s.car_id
        JOIN trims t      ON t.trim_id = c.trim_id
        JOIN car_models m ON m.model_id = t.model_id
        JOIN brands b     ON b.brand_id = m.brand_id
        WHERE s.sale_date BETWEEN ${from}::date AND ${to}::date
          AND (${cond}::text IS NULL OR c.car_condition = ${cond}::text)
        GROUP BY b.brand_name
        ORDER BY revenue DESC`;
      return {
        totals: [
          { label: 'Марок', value: rows.length },
          { label: 'Угод', value: rows.reduce((s, r) => s + r.sales, 0) },
          { label: 'Виручка', value: u.money(rows.reduce((s, r) => s + n(r.revenue), 0)) },
          { label: 'Маржа', value: u.money(rows.reduce((s, r) => s + n(r.margin), 0)) },
        ],
        columns: ['Марка', 'Продажів', 'Виручка', 'Знижки', 'Маржа', 'Середній чек', 'Рентабельність'],
        align: [0, 1, 1, 1, 1, 1, 1],
        rows: rows.map((r) => [
          `<b>${u.esc(r.brand_name)}</b>`, r.sales, u.money(r.revenue), u.money(r.discounts), u.money(r.margin), u.money(r.avg_check),
          `${((n(r.margin) / (n(r.revenue) - n(r.margin))) * 100).toFixed(1)}%`,
        ]),
        chart: { labels: rows.map((r) => r.brand_name), values: rows.map((r) => n(r.revenue)), money: true, title: 'Виручка за марками' },
      };
    },
  },

  // 5. Динаміка продажів по місяцях
  monthly: {
    title: 'Продажі по місяцях',
    icon: 'graph-up',
    description: 'Динаміка продажів: групування за місяцем (date_trunc), кількість договорів, виручка та сума отриманих платежів. Фільтр за роком і способом оплати.',
    async filters() {
      return [
        { name: 'year', label: 'Рік', type: 'select', options: opts(['2025', '2026', '2027']) },
        { name: 'payment', label: 'Спосіб оплати', type: 'select', options: opts(ENUMS.paymentType) },
      ];
    },
    async run(q) {
      const year = q.year ? Number(q.year) : null;
      const pay = q.payment || null;
      const rows = await prisma.$queryRaw`
        SELECT to_char(date_trunc('month', s.sale_date), 'YYYY-MM') AS month,
               COUNT(*)::int                       AS sales,
               SUM(s.sale_price)                   AS revenue,
               SUM(s.discount_amount)              AS discounts,
               SUM(fn_sale_paid(s.sale_id))        AS paid
        FROM sales s
        WHERE (${year}::int IS NULL OR EXTRACT(YEAR FROM s.sale_date) = ${year}::int)
          AND (${pay}::text IS NULL OR s.payment_type = ${pay}::text)
        GROUP BY 1
        ORDER BY 1`;
      return {
        totals: [
          { label: 'Місяців', value: rows.length },
          { label: 'Угод', value: rows.reduce((s, r) => s + r.sales, 0) },
          { label: 'Виручка', value: u.money(rows.reduce((s, r) => s + n(r.revenue), 0)) },
        ],
        columns: ['Місяць', 'Договорів', 'Виручка', 'Знижки', 'Отримано платежів'],
        align: [0, 1, 1, 1, 1],
        rows: rows.map((r) => [r.month, r.sales, u.money(r.revenue), u.money(r.discounts), u.money(r.paid)]),
        chart: { labels: rows.map((r) => r.month), values: rows.map((r) => n(r.revenue)), money: true, title: 'Виручка по місяцях' },
      };
    },
  },

  // 6. Баланс розрахунків за договорами (представлення v_sale_balance)
  balance: {
    title: 'Розрахунки за договорами',
    icon: 'wallet2',
    description: 'Сума до сплати (авто + додаткові послуги), отримані платежі та заборгованість за кожним договором. Дані з представлення v_sale_balance.',
    async filters() {
      return [
        { name: 'debt', label: 'Лише із заборгованістю', type: 'select', options: [{ value: '1', label: 'так' }] },
        { name: 'status', label: 'Статус договору', type: 'select', options: opts(ENUMS.saleStatus) },
      ];
    },
    async run(q) {
      const debt = q.debt === '1';
      const st = q.status || null;
      const rows = await prisma.$queryRaw`
        SELECT * FROM v_sale_balance
        WHERE (${debt} = FALSE OR balance > 0)
          AND (${st}::text IS NULL OR status = ${st}::text)
        ORDER BY balance DESC, sale_id`;
      return {
        totals: [
          { label: 'Договорів', value: rows.length },
          { label: 'До сплати', value: u.money(rows.reduce((s, r) => s + n(r.total_due), 0)) },
          { label: 'Сплачено', value: u.money(rows.reduce((s, r) => s + n(r.paid), 0)) },
          { label: 'Заборгованість', value: u.money(rows.reduce((s, r) => s + n(r.balance), 0)) },
        ],
        columns: ['Договір', 'Клієнт', 'Ціна авто', 'Послуги', 'До сплати', 'Сплачено', 'Залишок', 'Статус'],
        align: [0, 0, 1, 1, 1, 1, 1, 0],
        rows: rows.map((r) => [
          `<b>${r.contract_number}</b>`, u.esc(r.client), u.money(r.sale_price), u.money(r.services_total), u.money(r.total_due),
          u.money(r.paid), n(r.balance) > 0 ? `<b class="text-danger">${u.money(r.balance)}</b>` : u.money(0), u.badge(r.status),
        ]),
      };
    },
  },

  // 7. Клієнти та їх покупки
  clients: {
    title: 'Клієнти та покупки',
    icon: 'people',
    description: 'Рейтинг клієнтів за сумою покупок із кількістю тест-драйвів. Фільтри: місто, мінімальна кількість покупок, згода на маркетингову розсилку.',
    async filters() {
      const cities = await prisma.clients.findMany({ distinct: ['city'], select: { city: true }, where: { city: { not: null } }, orderBy: { city: 'asc' } });
      return [
        { name: 'city', label: 'Місто', type: 'select', options: opts(cities.map((c) => c.city)) },
        { name: 'min', label: 'Покупок не менше', type: 'number' },
        { name: 'consent', label: 'Згода на розсилку', type: 'select', options: [{ value: '1', label: 'так' }, { value: '0', label: 'ні' }] },
      ];
    },
    async run(q) {
      const clients = await prisma.clients.findMany({
        where: { city: q.city || undefined, marketing_consent: q.consent ? q.consent === '1' : undefined },
        include: { sales: { select: { sale_price: true, sale_date: true } }, _count: { select: { test_drives: true, reservations: true } } },
      });
      const min = parseInt(q.min, 10) || 0;
      const data = clients
        .map((c) => ({ c, cnt: c.sales.length, sum: c.sales.reduce((s, x) => s + n(x.sale_price), 0), last: c.sales.map((x) => x.sale_date).sort().pop() }))
        .filter((d) => d.cnt >= min)
        .sort((a, b) => b.sum - a.sum);
      return {
        totals: [
          { label: 'Клієнтів', value: data.length },
          { label: 'З покупками', value: data.filter((d) => d.cnt > 0).length },
          { label: 'Сума покупок', value: u.money(data.reduce((s, d) => s + d.sum, 0)) },
        ],
        columns: ['Клієнт', 'Місто', 'Телефон', 'Тест-драйвів', 'Бронювань', 'Покупок', 'Сума', 'Остання покупка'],
        align: [0, 0, 0, 1, 1, 1, 1, 0],
        rows: data.map((d) => [
          u.esc(u.fullName(d.c)), u.esc(d.c.city || '—'), u.esc(d.c.phone), d.c._count.test_drives, d.c._count.reservations, d.cnt,
          u.money(d.sum), u.date(d.last),
        ]),
      };
    },
  },

  // 8. Тест-драйви та конверсія у продаж
  testdrives: {
    title: 'Тест-драйви та конверсія',
    icon: 'speedometer',
    description: 'Тест-драйви з відміткою, чи купив клієнт саме цей автомобіль після поїздки. Розраховується конверсія тест-драйвів у продажі.',
    async filters() {
      return [
        { name: 'from', label: 'Дата з', type: 'date' },
        { name: 'to', label: 'Дата по', type: 'date' },
        { name: 'status', label: 'Статус', type: 'select', options: opts(ENUMS.tdStatus) },
        { name: 'manager', label: 'Менеджер', type: 'select', options: await managerOptions() },
      ];
    },
    async run(q) {
      const rows = await prisma.test_drives.findMany({
        where: {
          start_time: { gte: dateOrNull(q.from) ?? undefined, lte: dateOrNull(q.to, true) ?? undefined },
          status: q.status || undefined,
          manager_id: q.manager ? Number(q.manager) : undefined,
        },
        include: { car: { include: { ...carInclude, sale: true } }, client: true, manager: true },
        orderBy: { start_time: 'desc' },
      });
      const bought = (r) => r.car.sale && r.car.sale.client_id === r.client_id;
      const done = rows.filter((r) => r.status === 'проведено');
      const conv = done.filter(bought).length;
      return {
        totals: [
          { label: 'Тест-драйвів', value: rows.length },
          { label: 'Проведено', value: done.length },
          { label: 'Завершились покупкою', value: conv },
          { label: 'Конверсія', value: done.length ? `${Math.round((conv / done.length) * 100)}%` : '—' },
        ],
        columns: ['Дата', 'Автомобіль', 'Клієнт', 'Менеджер', 'Статус', 'Відгук', 'Купив?'],
        align: [0, 0, 0, 0, 0, 0, 0],
        rows: rows.map((r) => [
          u.datetime(r.start_time), u.esc(u.carName(r.car)), u.esc(u.shortName(r.client)), u.esc(u.shortName(r.manager)), u.badge(r.status),
          `<small>${u.esc(r.feedback || '')}</small>`, bought(r) ? `<span class="badge text-bg-success">так, ${r.car.sale.contract_number}</span>` : '—',
        ]),
      };
    },
  },
};

// 9–10. Зведені таблиці (pivot) з вибором вимірів і показника.
// Вирази для вимірів беруться лише з «білого списку», тому підстановка через Prisma.raw безпечна.
const PIVOTS = {
  pivot_stock: {
    title: 'Зведена таблиця: склад',
    icon: 'grid-3x3',
    description: 'Зведена таблиця автомобілів: довільний вибір рядків, стовпців та показника (кількість, сума цін, середня ціна, середній пробіг). Фільтр за статусом.',
    from: `cars c JOIN trims t ON t.trim_id = c.trim_id JOIN car_models m ON m.model_id = t.model_id
           JOIN brands b ON b.brand_id = m.brand_id JOIN colors col ON col.color_id = c.color_id`,
    dims: {
      brand: ['Марка', 'b.brand_name'], body: ['Тип кузова', 'm.body_type'], fuel: ['Паливо', 't.fuel_type'],
      transmission: ['КПП', 't.transmission_type'], condition: ['Стан', 'c.car_condition'], status: ['Статус', 'c.status'],
      color: ['Колір', 'col.color_name'], year: ['Рік випуску', 'c.manufacture_year::text'],
    },
    measures: {
      count: ['Кількість', 'COUNT(*)'], sum: ['Сума цін, $', 'SUM(c.price)'], avg: ['Середня ціна, $', 'ROUND(AVG(c.price))'],
      mileage: ['Середній пробіг, км', 'ROUND(AVG(c.mileage))'],
    },
    filter: { name: 'status', label: 'Статус авто', column: 'c.status', options: ENUMS.carStatus },
    defaults: { rows: 'brand', cols: 'status', measure: 'count' },
  },
  pivot_sales: {
    title: 'Зведена таблиця: продажі',
    icon: 'table',
    description: 'Зведена таблиця договорів: рядки та стовпці — марка, менеджер, місяць, спосіб оплати, тип кузова, стан авто; показник — кількість, виручка, знижки або маржа.',
    from: `sales s JOIN cars c ON c.car_id = s.car_id JOIN trims t ON t.trim_id = c.trim_id
           JOIN car_models m ON m.model_id = t.model_id JOIN brands b ON b.brand_id = m.brand_id
           JOIN managers mg ON mg.manager_id = s.manager_id`,
    dims: {
      brand: ['Марка', 'b.brand_name'], manager: ['Менеджер', "mg.last_name || ' ' || mg.first_name"],
      month: ['Місяць', "to_char(s.sale_date, 'YYYY-MM')"], payment: ['Спосіб оплати', 's.payment_type'],
      body: ['Тип кузова', 'm.body_type'], condition: ['Стан авто', 'c.car_condition'], status: ['Статус договору', 's.status'],
    },
    measures: {
      count: ['Кількість', 'COUNT(*)'], revenue: ['Виручка, $', 'SUM(s.sale_price)'],
      discount: ['Знижки, $', 'SUM(s.discount_amount)'], margin: ['Маржа, $', 'SUM(s.sale_price - c.purchase_price)'],
    },
    filter: { name: 'payment_f', label: 'Спосіб оплати', column: 's.payment_type', options: ENUMS.paymentType },
    defaults: { rows: 'brand', cols: 'payment', measure: 'revenue' },
  },
};

for (const [key, p] of Object.entries(PIVOTS)) {
  reports[key] = {
    title: p.title, icon: p.icon, description: p.description,
    async filters() {
      const dimOpts = Object.entries(p.dims).map(([v, [l]]) => ({ value: v, label: l }));
      return [
        { name: 'rows', label: 'Рядки', type: 'select', options: dimOpts, required: true, default: p.defaults.rows },
        { name: 'cols', label: 'Стовпці', type: 'select', options: dimOpts, required: true, default: p.defaults.cols },
        { name: 'measure', label: 'Показник', type: 'select', options: Object.entries(p.measures).map(([v, [l]]) => ({ value: v, label: l })), required: true, default: p.defaults.measure },
        { name: p.filter.name, label: p.filter.label, type: 'select', options: opts(p.filter.options) },
      ];
    },
    async run(q) {
      const r = p.dims[q.rows] ? q.rows : p.defaults.rows;
      const c = p.dims[q.cols] ? q.cols : p.defaults.cols;
      const m = p.measures[q.measure] ? q.measure : p.defaults.measure;
      const fv = q[p.filter.name] || null;
      const sql = Prisma.sql`
        SELECT ${Prisma.raw(p.dims[r][1])} AS r, ${Prisma.raw(p.dims[c][1])} AS c, ${Prisma.raw(p.measures[m][1])} AS v
        FROM ${Prisma.raw(p.from)}
        WHERE (${fv}::text IS NULL OR ${Prisma.raw(p.filter.column)} = ${fv}::text)
        GROUP BY 1, 2 ORDER BY 1, 2`;
      const data = await prisma.$queryRaw(sql);
      const rowKeys = [...new Set(data.map((d) => d.r))];
      const colKeys = [...new Set(data.map((d) => d.c))].sort();
      const cell = Object.fromEntries(data.map((d) => [`${d.r}|${d.c}`, n(d.v)]));
      const isAvg = m === 'avg' || m === 'mileage';
      const fmt = (v) => (v === undefined ? '' : m === 'count' || m === 'mileage' ? u.num(v) : u.money(v));
      const rowsOut = rowKeys.map((rk) => {
        const vals = colKeys.map((ck) => cell[`${rk}|${ck}`]);
        const tot = vals.reduce((s, v) => s + (v || 0), 0);
        return [`<b>${u.esc(rk)}</b>`, ...vals.map(fmt), isAvg ? '' : `<b>${fmt(tot)}</b>`];
      });
      if (!isAvg) {
        const colTot = colKeys.map((ck) => rowKeys.reduce((s, rk) => s + (cell[`${rk}|${ck}`] || 0), 0));
        rowsOut.push(['<b>Разом</b>', ...colTot.map((v) => `<b>${fmt(v)}</b>`), `<b>${fmt(colTot.reduce((a, b) => a + b, 0))}</b>`]);
      }
      return {
        pivot: true,
        caption: `${p.measures[m][0]}: ${p.dims[r][0].toLowerCase()} × ${p.dims[c][0].toLowerCase()}`,
        columns: [`${p.dims[r][0]} \\ ${p.dims[c][0]}`, ...colKeys.map(u.esc), isAvg ? '' : 'Разом'],
        align: [0, ...colKeys.map(() => 1), 1],
        rows: rowsOut,
      };
    },
  };
}

router.get('/', (req, res) => res.render('admin/reports', { reports }));

router.get('/:key', async (req, res, next) => {
  const rep = reports[req.params.key];
  if (!rep) return res.status(404).render('error', { message: 'Звіт не знайдено' });
  try {
    const filters = await rep.filters(req.query);
    const q = { ...req.query };
    for (const f of filters) if (q[f.name] === undefined && f.default) q[f.name] = f.default;
    const result = await rep.run(q);
    res.render('admin/report', { rep, key: req.params.key, filters, q, result, reports });
  } catch (err) { next(err); }
});

module.exports = { router, reports };
