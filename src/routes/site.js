// Публічна частина сайту автосалону: головна, каталог з розширеним пошуком,
// картка автомобіля, запис на тест-драйв.
const express = require('express');
const { prisma } = require('../db');
const { ENUMS, carInclude } = require('../entities');
const u = require('../util');

const router = express.Router();
const ON_SALE = ['в наявності', 'резерв'];
const mainPhoto = { photos: { where: { is_main: true }, take: 1 } };

router.get('/', async (req, res, next) => {
  try {
    const [inStock, brands, latest, soldCount, bodyStats] = await Promise.all([
      prisma.cars.count({ where: { status: { in: ON_SALE } } }),
      prisma.brands.findMany({
        orderBy: { brand_name: 'asc' },
        include: { car_models: { include: { trims: { include: { _count: { select: { cars: { where: { status: { in: ON_SALE } } } } } } } } } },
      }),
      prisma.cars.findMany({
        where: { status: 'в наявності' }, orderBy: { arrival_date: 'desc' }, take: 6,
        include: { ...carInclude, color: true, ...mainPhoto },
      }),
      prisma.sales.count(),
      prisma.cars.groupBy({ by: ['car_condition'], where: { status: { in: ON_SALE } }, _count: { _all: true }, _min: { price: true } }),
    ]);
    const brandCards = brands.map((b) => ({
      ...b,
      available: b.car_models.flatMap((m) => m.trims).reduce((s, t) => s + t._count.cars, 0),
    }));
    res.render('site/home', { inStock, brands: brandCards, latest, soldCount, bodyStats });
  } catch (err) { next(err); }
});

// Каталог: розширений пошук автомобілів (вкладені фільтри Prisma по зв'язаних таблицях)
router.get('/catalog', async (req, res, next) => {
  try {
    const q = req.query;
    const num = (v) => (v !== undefined && v !== '' && !Number.isNaN(Number(v)) ? Number(v) : undefined);
    const where = {
      status: q.status === 'all' ? undefined : { in: ON_SALE },
      car_condition: q.condition || undefined,
      price: { gte: num(q.price_min), lte: num(q.price_max) },
      manufacture_year: { gte: num(q.year_min), lte: num(q.year_max) },
      mileage: { lte: num(q.mileage_max) },
      had_accident: q.no_accident ? false : undefined,
      trim: {
        fuel_type: q.fuel || undefined,
        transmission_type: q.transmission || undefined,
        drive_type: q.drive || undefined,
        model: { brand_id: num(q.brand), body_type: q.body || undefined },
      },
    };
    if (q.q) {
      where.OR = [
        { title: { contains: q.q, mode: 'insensitive' } },
        { description: { contains: q.q, mode: 'insensitive' } },
        { trim: { model: { model_name: { contains: q.q, mode: 'insensitive' } } } },
        { trim: { model: { brand: { brand_name: { contains: q.q, mode: 'insensitive' } } } } },
      ];
    }
    const sorts = {
      new: { arrival_date: 'desc' }, price_asc: { price: 'asc' }, price_desc: { price: 'desc' },
      year: { manufacture_year: 'desc' }, mileage: { mileage: 'asc' },
    };
    const [cars, agg, brands] = await Promise.all([
      prisma.cars.findMany({ where, orderBy: sorts[q.sort] || sorts.new, include: { ...carInclude, color: true, ...mainPhoto } }),
      prisma.cars.aggregate({ where, _count: { _all: true }, _min: { price: true }, _max: { price: true }, _avg: { price: true } }),
      prisma.brands.findMany({ orderBy: { brand_name: 'asc' } }),
    ]);
    res.render('site/catalog', { cars, agg, brands, q, E: ENUMS });
  } catch (err) { next(err); }
});

async function loadCar(id) {
  return prisma.cars.findUnique({
    where: { car_id: id },
    include: {
      ...carInclude, color: true, supplier: true,
      photos: { orderBy: { sort_order: 'asc' } },
      price_history: { orderBy: { changed_at: 'asc' } },
      installed_options: { include: { option: { include: { category: true } } } },
      trim: {
        include: {
          model: { include: { brand: true } },
          trim_options: { include: { option: { include: { category: true } } }, orderBy: { option_id: 'asc' } },
        },
      },
    },
  });
}

router.get('/cars/:id', async (req, res, next) => {
  try {
    const car = await loadCar(Number(req.params.id));
    if (!car) return res.status(404).render('error', { message: 'Автомобіль не знайдено' });
    const similar = await prisma.cars.findMany({
      where: { status: 'в наявності', car_id: { not: car.car_id }, trim: { model: { body_type: car.trim.model.body_type } } },
      include: { ...carInclude, color: true, ...mainPhoto }, take: 3,
    });
    res.render('site/car', { car, similar, form: {}, errors: [], ok: req.query.ok });
  } catch (err) { next(err); }
});

// Запис на тест-драйв: у транзакції знаходимо або створюємо клієнта та
// створюємо тест-драйв. Перевірки (посвідчення водія, вік, перетин у часі,
// авто не продане) виконують обмеження і тригери БД.
router.post('/cars/:id/test-drive', async (req, res, next) => {
  const carId = Number(req.params.id);
  const f = req.body;
  const errors = [];
  if (!f.last_name || !f.first_name || !f.phone || !f.birth_date || !f.date || !f.time) errors.push('Заповніть усі обов’язкові поля.');
  if (!errors.length) {
    try {
      const start = new Date(`${f.date}T${f.time}:00Z`);
      const end = new Date(start.getTime() + 60 * 60 * 1000);
      await prisma.$transaction(async (tx) => {
        let client = await tx.clients.findUnique({ where: { phone: f.phone.trim() } });
        if (!client) {
          client = await tx.clients.create({
            data: {
              last_name: f.last_name.trim(), first_name: f.first_name.trim(), phone: f.phone.trim(),
              birth_date: new Date(`${f.birth_date}T00:00:00Z`), email: f.email?.trim() || null,
              driver_license: f.driver_license?.trim().toUpperCase() || null, marketing_consent: f.consent === 'on',
              notes: 'Зареєстрований через сайт (запис на тест-драйв)',
            },
          });
        } else if (!client.driver_license && f.driver_license) {
          client = await tx.clients.update({ where: { client_id: client.client_id }, data: { driver_license: f.driver_license.trim().toUpperCase() } });
        }
        // вільний менеджер з продажу, який працює і не зайнятий у цей час
        const manager = await tx.managers.findFirst({
          where: {
            fire_date: null,
            test_drives: { none: { status: { in: ['заплановано', 'проведено'] }, start_time: { lt: end }, end_time: { gt: start } } },
          },
          orderBy: [{ test_drives: { _count: 'asc' } }, { manager_id: 'desc' }],
        });
        if (!manager) throw new Error('На обраний час усі менеджери зайняті. Оберіть інший час.');
        await tx.test_drives.create({
          data: { car_id: carId, client_id: client.client_id, manager_id: manager.manager_id, start_time: start, end_time: end, feedback: f.comment?.trim() || null },
        });
      });
      return res.redirect(`/cars/${carId}?ok=1#test-drive`);
    } catch (err) { errors.push(u.dbError(err)); }
  }
  try {
    const car = await loadCar(carId);
    res.status(422).render('site/car', { car, similar: [], form: f, errors, ok: null });
  } catch (err) { next(err); }
});

module.exports = router;
