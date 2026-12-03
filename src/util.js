// Допоміжні функції: форматування значень та обробка помилок СУБД

const money = (v) => {
  if (v === null || v === undefined || v === '') return '—';
  const n = Number(v);
  return '$' + n.toLocaleString('uk-UA', { minimumFractionDigits: 0, maximumFractionDigits: 2 });
};

const num = (v, digits = 0) =>
  v === null || v === undefined ? '—' : Number(v).toLocaleString('uk-UA', { maximumFractionDigits: digits });

// Дати зберігаються як DATE / TIMESTAMP без часової зони: працюємо в UTC,
// щоб значення не «зсувалися» на годинний пояс сервера.
const date = (d) => (d ? new Date(d).toISOString().slice(0, 10).split('-').reverse().join('.') : '—');
const datetime = (d) => (d ? `${date(d)} ${new Date(d).toISOString().slice(11, 16)}` : '—');
const isoDate = (d) => (d ? new Date(d).toISOString().slice(0, 10) : '');
const isoDateTime = (d) => (d ? new Date(d).toISOString().slice(0, 16) : '');

const fullName = (p) => (p ? [p.last_name, p.first_name, p.middle_name].filter(Boolean).join(' ') : '—');
const shortName = (p) => (p ? `${p.last_name} ${p.first_name}` : '—');
const carName = (c) =>
  c && c.trim ? `${c.trim.model.brand.brand_name} ${c.trim.model.model_name} ${c.trim.trim_name}` : '—';

const esc = (s) =>
  String(s ?? '').replace(/[&<>"']/g, (ch) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));

const STATUS_COLORS = {
  'в наявності': 'success', резерв: 'warning', продано: 'secondary', 'знято з продажу': 'dark',
  заплановано: 'primary', проведено: 'success', скасовано: 'secondary', 'клієнт не прийшов': 'danger',
  активне: 'warning', скасоване: 'secondary', прострочене: 'danger', оформлено: 'info',
  оплачено: 'primary', видано: 'success', 'на розгляді': 'warning', схвалено: 'info',
  відхилено: 'danger', діючий: 'success', закрито: 'secondary',
};
const badge = (s) => `<span class="badge text-bg-${STATUS_COLORS[s] || 'light'}">${esc(s)}</span>`;

// Перетворення помилок Prisma / PostgreSQL на зрозумілі повідомлення.
// Більшість бізнес-правил реалізовано в БД (CHECK, UNIQUE, EXCLUDE, тригери),
// тому застосунок показує користувачу текст, сформований СУБД.
function dbError(err) {
  const msg = String(err && err.message ? err.message : err);
  if (err && err.code === 'P2002') {
    const fields = (err.meta && err.meta.target) || [];
    return `Порушено унікальність: запис зі значенням поля «${[].concat(fields).join(', ')}» вже існує.`;
  }
  if (err && err.code === 'P2003') {
    return 'Операцію відхилено: запис пов’язаний з іншими даними (обмеження зовнішнього ключа).';
  }
  if (err && err.code === 'P2025') return 'Запис не знайдено.';
  let m = msg.match(/violates check constraint \\?"(\w+)\\?"/);
  if (m) return `Дані не відповідають обмеженню цілісності CHECK «${m[1]}».`;
  m = msg.match(/violates exclusion constraint \\?"(\w+)\\?"/);
  if (m) return `Конфлікт у часі: обмеження EXCLUDE «${m[1]}» (авто або менеджер вже зайняті в цей час).`;
  m = msg.match(/violates foreign key constraint/);
  if (m) return 'Операцію відхилено обмеженням зовнішнього ключа.';
  m = msg.match(/violates not-null constraint/);
  if (m) return 'Не заповнено обов’язкове поле.';
  m = msg.match(/message: "(?:ERROR: )?([^"]+)"/) || msg.match(/ERROR: ([^\n`"]+)/);
  if (m) return m[1];
  if (err && err.name === 'PrismaClientValidationError') {
    const last = msg.trim().split('\n').pop();
    return 'Некоректні дані форми: ' + last;
  }
  return msg.split('\n').filter(Boolean).pop();
}

module.exports = {
  money, num, date, datetime, isoDate, isoDateTime, fullName, shortName, carName, esc, badge, dbError,
};
