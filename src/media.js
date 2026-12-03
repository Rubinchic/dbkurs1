// Фотографії автомобілів для прототипу.
// У БД зберігаються лише URL фото (car_photos.photo_url, вигляд /media/cars/:id/:view.jpg).
// Сервер віддає за цими адресами реальні фото відповідної моделі з Wikimedia Commons
// (public/img/cars, перелік авторів і ліцензій — public/img/cars/CREDITS.md);
// якщо фото для авто немає, малюється стилізоване SVG-зображення у кольорі авто.
const path = require('path');
const fs = require('fs');
const express = require('express');
const { prisma } = require('./db');
const { carInclude } = require('./entities');
const u = require('./util');

const router = express.Router();
const PHOTO_DIR = path.join(__dirname, '..', 'public', 'img', 'cars');
const PHOTOS = JSON.parse(fs.readFileSync(path.join(PHOTO_DIR, 'photos.json'), 'utf8'));

const COLORS = {
  Білий: '#f4f5f7', Чорний: '#1f2329', Сірий: '#7d848d', Сріблястий: '#c3c8cf', Синій: '#2557a7',
  Червоний: '#b3202a', Зелений: '#2f6b4f', 'Сірий матовий': '#5d6166',
};

// силуети: [кузов, дах/скло] — шляхи для різних типів кузова
const SHAPES = {
  sedan: ['M60 205 Q62 175 110 168 L200 160 Q245 118 300 112 L420 110 Q470 112 520 160 L600 170 Q640 178 642 205 L642 222 L60 222 Z',
    'M215 160 Q255 126 300 122 L355 121 L355 160 Z M368 121 L420 121 Q455 124 495 160 L368 160 Z'],
  suv: ['M56 214 Q56 150 98 144 L172 136 Q200 78 262 70 L486 68 Q526 70 552 134 L606 142 Q646 150 648 214 L648 232 L56 232 Z',
    'M190 136 Q216 88 266 82 L352 81 L352 136 Z M364 81 L480 81 Q512 84 534 136 L364 136 Z'],
  hatch: ['M70 208 Q72 175 115 168 L205 158 Q250 112 310 106 L470 104 Q520 108 560 165 Q600 175 615 205 L615 222 L70 222 Z',
    'M222 158 Q258 120 312 115 L370 114 L370 158 Z M382 114 L465 114 Q505 118 540 158 L382 158 Z'],
};
const shapeFor = (body) => (['кросовер', 'позашляховик', 'мінівен', 'пікап'].includes(body) ? 'suv'
  : ['хетчбек', 'універсал'].includes(body) ? 'hatch' : 'sedan');

function svgCar({ color, title, subtitle, body, view }) {
  const [bodyPath, glass] = SHAPES[shapeFor(body)];
  const light = ['#f4f5f7', '#c3c8cf'].includes(color);
  if (view === 'interior' || view === 'screen') {
    return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 700 400">
<defs><linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#2b3038"/><stop offset="1" stop-color="#111418"/></linearGradient></defs>
<rect width="700" height="400" fill="url(#bg)"/>
<path d="M0 260 Q350 170 700 260 L700 400 L0 400 Z" fill="#1b1f25"/>
<rect x="250" y="150" width="200" height="${view === 'screen' ? 120 : 80}" rx="10" fill="#0d1b2a" stroke="#3a7bd5" stroke-width="2"/>
<rect x="265" y="165" width="80" height="10" rx="5" fill="#3a7bd5"/><rect x="265" y="185" width="150" height="6" rx="3" fill="#4b5563"/>
<rect x="265" y="198" width="120" height="6" rx="3" fill="#4b5563"/>
<circle cx="150" cy="300" r="85" fill="none" stroke="#3b4048" stroke-width="18"/><circle cx="150" cy="300" r="20" fill="#3b4048"/>
<text x="350" y="370" fill="#9aa3ad" font-family="Arial, sans-serif" font-size="20" text-anchor="middle">${u.esc(title)} · ${view === 'screen' ? 'мультимедіа' : 'салон'}</text>
</svg>`;
  }
  const flip = view === 'side' ? '' : 'transform="translate(700 0) scale(-1 1)"';
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 700 400">
<defs>
 <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#e9eef5"/><stop offset="1" stop-color="#cfd8e3"/></linearGradient>
 <linearGradient id="paint" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${color}" stop-opacity="0.85"/><stop offset="0.55" stop-color="${color}"/><stop offset="1" stop-color="#000" stop-opacity="0.35"/></linearGradient>
</defs>
<rect width="700" height="400" fill="url(#bg)"/>
<ellipse cx="350" cy="268" rx="300" ry="18" fill="#000" opacity="0.18"/>
<g ${flip}>
 <path d="${bodyPath}" fill="url(#paint)" stroke="${light ? '#9aa3ad' : '#111'}" stroke-width="2"/>
 <path d="${glass}" fill="#26323f" opacity="0.85"/>
 <rect x="600" y="182" width="34" height="10" rx="4" fill="#ffd34d"/><rect x="64" y="182" width="24" height="10" rx="4" fill="#d62f2f"/>
 <g fill="#1b1d21"><circle cx="170" cy="225" r="40"/><circle cx="530" cy="225" r="40"/></g>
 <g fill="#aab2bd"><circle cx="170" cy="225" r="20"/><circle cx="530" cy="225" r="20"/></g>
</g>
<text x="350" y="330" fill="#1f2937" font-family="Arial, sans-serif" font-size="30" font-weight="700" text-anchor="middle">${u.esc(title)}</text>
<text x="350" y="362" fill="#4b5563" font-family="Arial, sans-serif" font-size="18" text-anchor="middle">${u.esc(subtitle)}</text>
</svg>`;
}

router.get('/media/cars/:id/:file', async (req, res, next) => {
  try {
    const car = await prisma.cars.findUnique({ where: { car_id: Number(req.params.id) }, include: { ...carInclude, color: true } });
    if (!car) return res.status(404).end();
    const view = req.params.file.replace(/\..*$/, '');
    const photo = (PHOTOS[car.car_id] || {})[view];
    if (photo) {
      return res.set('Cache-Control', 'public, max-age=86400').sendFile(path.join(PHOTO_DIR, photo));
    }
    res.type('image/svg+xml').set('Cache-Control', 'public, max-age=3600').send(svgCar({
      color: COLORS[car.color.color_name] || '#8a9099',
      title: `${car.trim.model.brand.brand_name} ${car.trim.model.model_name}`,
      subtitle: `${car.trim.trim_name} · ${car.manufacture_year} · ${car.color.color_name}`,
      body: car.trim.model.body_type,
      view,
    }));
  } catch (err) { next(err); }
});

// Перелік авторів і ліцензій фото (вимога ліцензій CC BY / CC BY-SA)
router.get('/photo-credits', (req, res) => {
  const rows = fs.readFileSync(path.join(PHOTO_DIR, 'CREDITS.md'), 'utf8').split('\n')
    .filter((l) => l.startsWith('| ') && !l.startsWith('| Файл'))
    .map((l) => l.split('|').slice(1, -1).map((c) => c.trim()));
  res.render('site/credits', { rows });
});

module.exports = router;
