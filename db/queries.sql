
-- ---------------------------------------------------------------------
-- 1. КАТАЛОГ ТА ХАРАКТЕРИСТИКИ
-- ---------------------------------------------------------------------

-- 1.1 Автомобілі в наявності з основними характеристиками
SELECT car_id, brand_name, model_name, trim_name, manufacture_year, car_condition,
       fuel_type, engine_volume, transmission_type, drive_type, mileage,
       color_name, price
FROM v_car_catalog
WHERE status = 'в наявності'
ORDER BY brand_name, model_name, price;

-- 1.2 Повна комплектація автомобіля (BMW X5, car_id = 5): стандарт + встановлені опції
SELECT category_name AS "Категорія", option_name AS "Опція",
       source AS "Джерело", price AS "Ціна"
FROM v_car_equipment
WHERE car_id = 5
ORDER BY category_name, source, option_name;

-- 1.3 Скільки опцій у кожній комплектації (стандартних / за доплату)
SELECT b.brand_name, m.model_name, t.trim_name,
       COUNT(*) FILTER (WHERE tro.availability = 'стандарт') AS standard_options,
       COUNT(*) FILTER (WHERE tro.availability = 'опція')    AS paid_options
FROM trims t
JOIN car_models m ON m.model_id = t.model_id
JOIN brands b     ON b.brand_id = m.brand_id
JOIN trim_options tro ON tro.trim_id = t.trim_id
GROUP BY b.brand_name, m.model_name, t.trim_name, t.trim_id
ORDER BY b.brand_name, m.model_name, t.trim_id;

-- 1.4 Картка авто: заголовок, опис, кількість фото
SELECT c.car_id, c.title, c.description,
       (SELECT COUNT(*) FROM car_photos p WHERE p.car_id = c.car_id) AS photos,
       c.price
FROM cars c
WHERE c.car_id IN (5, 6, 18);

-- 1.5 Підбір вживаного авто: пробіг до 100 тис. км, ціна до 30 000, без ДТП
SELECT car_id, brand_name, model_name, manufacture_year, fuel_type,
       transmission_type, mileage, price
FROM v_car_catalog vc
WHERE car_condition = 'вживаний'
  AND status = 'в наявності'
  AND mileage < 100000
  AND price < 30000
  AND NOT (SELECT had_accident FROM cars WHERE cars.car_id = vc.car_id)
ORDER BY price;

-- 1.6 Пошук за додатковими характеристиками (JSONB): багажник від 580 л
SELECT b.brand_name, m.model_name, t.trim_name,
       (t.specs->>'trunk_l')::INT AS trunk_l,
       t.specs->>'consumption_l_100km' AS consumption_l_100km
FROM trims t
JOIN car_models m ON m.model_id = t.model_id
JOIN brands b     ON b.brand_id = m.brand_id
WHERE (t.specs->>'trunk_l')::INT >= 580
ORDER BY trunk_l DESC, brand_name;

-- 1.7 Авто, на яких встановлено панорамний люк
SELECT c.car_id, b.brand_name, m.model_name, co.installed_price
FROM car_options co
JOIN options o     ON o.option_id = co.option_id
JOIN cars c        ON c.car_id = co.car_id
JOIN trims t       ON t.trim_id = c.trim_id
JOIN car_models m  ON m.model_id = t.model_id
JOIN brands b      ON b.brand_id = m.brand_id
WHERE o.option_name = 'Панорамний люк';

-- ---------------------------------------------------------------------
-- 2. СКЛАД
-- ---------------------------------------------------------------------

-- 2.1 Залишки на складі: скільки днів авто очікує продажу та потенційна маржа
SELECT car_id, brand_name, model_name, c.status,
       CURRENT_DATE - c.arrival_date AS days_in_stock,
       c.purchase_price, c.price, c.price - c.purchase_price AS potential_margin
FROM v_car_catalog vc
JOIN cars c USING (car_id)
WHERE c.status IN ('в наявності', 'резерв')
ORDER BY days_in_stock DESC;

-- 2.2 Кількість авто та середня ціна по марках і статусах
SELECT brand_name, status, COUNT(*) AS cars_count, ROUND(AVG(price), 2) AS avg_price
FROM v_car_catalog
GROUP BY brand_name, status
ORDER BY brand_name, status;

-- 2.3 Історія змін ціни
SELECT c.car_id, c.title, h.old_price, h.new_price, h.changed_at
FROM car_price_history h
JOIN cars c ON c.car_id = h.car_id
WHERE h.old_price IS NOT NULL
ORDER BY c.car_id, h.history_id;

-- ---------------------------------------------------------------------
-- 3. КЛІЄНТИ, ТЕСТ-ДРАЙВИ, БРОНЮВАННЯ
-- ---------------------------------------------------------------------

-- 3.1 Тест-драйви та результат: чи купив клієнт цей автомобіль
SELECT td.test_drive_id, cl.last_name AS client, b.brand_name || ' ' || m.model_name AS car,
       td.start_time, td.status,
       CASE WHEN s.sale_id IS NOT NULL THEN 'купив' ELSE 'ще не купив' END AS result
FROM test_drives td
JOIN clients cl   ON cl.client_id = td.client_id
JOIN cars c       ON c.car_id = td.car_id
JOIN trims t      ON t.trim_id = c.trim_id
JOIN car_models m ON m.model_id = t.model_id
JOIN brands b     ON b.brand_id = m.brand_id
LEFT JOIN sales s ON s.car_id = td.car_id AND s.client_id = td.client_id
ORDER BY td.start_time;

-- 3.2 Активні бронювання
SELECT r.reservation_id, cl.last_name || ' ' || cl.first_name AS client,
       b.brand_name || ' ' || m.model_name AS car,
       r.reserved_at, r.expires_at, r.deposit_amount,
       mg.last_name AS manager
FROM reservations r
JOIN clients cl   ON cl.client_id = r.client_id
JOIN managers mg  ON mg.manager_id = r.manager_id
JOIN cars c       ON c.car_id = r.car_id
JOIN trims t      ON t.trim_id = c.trim_id
JOIN car_models m ON m.model_id = t.model_id
JOIN brands b     ON b.brand_id = m.brand_id
WHERE r.status = 'активне'
ORDER BY r.expires_at;

-- 3.3 Клієнти та кількість їх покупок із сумою
SELECT cl.client_id, cl.last_name || ' ' || cl.first_name AS client, cl.city,
       COUNT(s.sale_id) AS purchases, COALESCE(SUM(s.sale_price), 0) AS total_spent
FROM clients cl
LEFT JOIN sales s ON s.client_id = cl.client_id
GROUP BY cl.client_id
ORDER BY total_spent DESC;

-- ---------------------------------------------------------------------
-- 4. ПРОДАЖІ ТА ФІНАНСИ
-- ---------------------------------------------------------------------

-- 4.1 Усі продажі з маржею
SELECT contract_number, sale_date, brand_name, model_name, client, manager,
       list_price, discount_amount, sale_price, payment_type, status, margin
FROM v_sales_report
ORDER BY sale_date;

-- 4.2 Баланс розрахунків за договорами (є заборгованість по договору 8)
SELECT contract_number, client, sale_price, services_total, total_due, paid, balance, status
FROM v_sale_balance
ORDER BY sale_id;

-- 4.3 Платежі за договором SA-2026-00003 (кредит + trade-in + завдаток)
SELECT p.payment_date, p.payment_method, p.amount, p.document_number, p.notes
FROM payments p
JOIN sales s ON s.sale_id = p.sale_id
WHERE s.contract_number = 'SA-2026-00003'
ORDER BY p.payment_id;

-- 4.4 Ефективність менеджерів та комісійні
SELECT manager, job_title, sales_count, revenue, commission_rate, commission
FROM v_manager_performance
ORDER BY revenue DESC;

-- 4.5 Виручка, знижки та маржа за марками
SELECT brand_name, COUNT(*) AS sold, SUM(sale_price) AS revenue,
       ROUND(AVG(discount_amount), 2) AS avg_discount, SUM(margin) AS total_margin
FROM v_sales_report
GROUP BY brand_name
ORDER BY revenue DESC;

-- 4.6 Виручка за способом оплати
SELECT payment_type, COUNT(*) AS contracts, SUM(sale_price) AS revenue
FROM sales
GROUP BY payment_type
ORDER BY revenue DESC;

-- 4.7 Кредити та лізинг
SELECT s.contract_number, cl.last_name AS client, f.financing_type, f.financier_name,
       f.financed_amount, f.down_payment, f.term_months, f.interest_rate,
       f.monthly_payment, f.status
FROM financing_agreements f
JOIN sales s    ON s.sale_id = f.sale_id
JOIN clients cl ON cl.client_id = s.client_id
ORDER BY f.agreement_date;

-- 4.8 Trade-in: оцінка, поточна ціна перепродажу та очікуваний прибуток
SELECT s.contract_number, b.brand_name || ' ' || m.model_name AS traded_car,
       ti.appraised_value, c.price AS resale_price,
       c.price - ti.appraised_value AS expected_profit, c.status
FROM trade_ins ti
JOIN sales s      ON s.sale_id = ti.sale_id
JOIN cars c       ON c.car_id = ti.car_id
JOIN trims t      ON t.trim_id = c.trim_id
JOIN car_models m ON m.model_id = t.model_id
JOIN brands b     ON b.brand_id = m.brand_id;

-- 4.9 Додаткові послуги: що найчастіше купують разом з авто
SELECT a.category, a.service_name, SUM(ss.quantity) AS qty, SUM(ss.quantity * ss.unit_price) AS revenue
FROM sale_services ss
JOIN additional_services a ON a.service_id = ss.service_id
GROUP BY a.category, a.service_name
ORDER BY revenue DESC;

-- 4.10 Гарантії за договорами
SELECT s.contract_number, cl.last_name AS client, w.warranty_type,
       w.start_date, w.end_date,
       ROUND((w.end_date - w.start_date) / 30.4) AS months,
       COALESCE(w.mileage_limit::TEXT, 'без обмеження') AS mileage_limit
FROM warranties w
JOIN sales s    ON s.sale_id = w.sale_id
JOIN clients cl ON cl.client_id = s.client_id
ORDER BY s.sale_id, w.start_date;

-- 4.11 Продажі по місяцях
SELECT to_char(sale_date, 'YYYY-MM') AS month, COUNT(*) AS sales, SUM(sale_price) AS revenue
FROM sales
GROUP BY 1
ORDER BY 1;

-- =====================================================================
-- 5. ПЕРЕВІРКА ОБМЕЖЕНЬ ЦІЛІСНОСТІ
-- Кожен тест намагається порушити правило; результат «ПЕРЕВІРЕНО» означає,
-- що СУБД відхилила некоректну операцію. Усі спроби відкочуються.
-- =====================================================================

CREATE OR REPLACE FUNCTION fn_expect_error(p_sql TEXT) RETURNS TEXT AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
        RAISE EXCEPTION USING ERRCODE = 'XX999', MESSAGE = 'операція виконалась';
    EXCEPTION
        WHEN SQLSTATE 'XX999' THEN
            RETURN 'ПОМИЛКА: обмеження НЕ спрацювало';
        WHEN OTHERS THEN
            RETURN 'ПЕРЕВІРЕНО [' || SQLSTATE || ']: ' || SQLERRM;
    END;
END $$ LANGUAGE plpgsql;

SELECT n AS "№", test AS "Що перевіряємо", result AS "Результат"
FROM (VALUES
 (1,  'Дубль VIN-коду (UNIQUE)',
      fn_expect_error($$INSERT INTO cars (trim_id,color_id,vin_code,manufacture_year,car_condition,purchase_price,price)
                        VALUES (1,1,'JTNB11HK5P3000101',2026,'новий',1000,2000)$$)),
 (2,  'Некоректний VIN (CHECK, літера O заборонена)',
      fn_expect_error($$INSERT INTO cars (trim_id,color_id,vin_code,manufacture_year,car_condition,purchase_price,price)
                        VALUES (1,1,'JTNB11HK5P3O00999',2026,'новий',1000,2000)$$)),
 (3,  'Нульова або від''ємна ціна (CHECK)',
      fn_expect_error($$UPDATE cars SET price = 0 WHERE car_id = 1$$)),
 (4,  'Новий авто з пробігом 5000 км (CHECK)',
      fn_expect_error($$INSERT INTO cars (trim_id,color_id,vin_code,manufacture_year,car_condition,mileage,purchase_price,price)
                        VALUES (1,1,'JTNB11HK5P3000998',2026,'новий',5000,1000,2000)$$)),
 (5,  'Вживаний авто без власників (CHECK)',
      fn_expect_error($$INSERT INTO cars (trim_id,color_id,vin_code,manufacture_year,car_condition,owners_count,purchase_price,price)
                        VALUES (1,1,'JTNB11HK5P3000997',2020,'вживаний',0,1000,2000)$$)),
 (6,  'Рік випуску з майбутнього (тригер)',
      fn_expect_error($$INSERT INTO cars (trim_id,color_id,vin_code,manufacture_year,car_condition,purchase_price,price)
                        VALUES (1,1,'JTNB11HK5P3000996',2090,'новий',1000,2000)$$)),
 (7,  'Електромобіль із об''ємом двигуна (CHECK у комплектації)',
      fn_expect_error($$INSERT INTO trims (model_id,trim_name,fuel_type,engine_volume,power_hp,transmission_type,drive_type,battery_capacity_kwh,base_price)
                        VALUES (8,'Test EV','електро',2.0,300,'автоматична','повний',60,40000)$$)),
 (8,  'Недопустимий тип палива (CHECK)',
      fn_expect_error($$INSERT INTO trims (model_id,trim_name,fuel_type,engine_volume,power_hp,transmission_type,drive_type,base_price)
                        VALUES (1,'Test','водень',2.0,150,'автоматична','передній',20000)$$)),
 (9,  'Встановити опцію, якої немає для комплектації (тригер)',
      fn_expect_error($$INSERT INTO car_options (car_id, option_id) VALUES (1, 31)$$)),
 (10, 'Дві головні фото в одного авто (часткове UNIQUE)',
      fn_expect_error($$INSERT INTO car_photos (car_id,photo_url,is_main) VALUES (1,'/x.jpg',TRUE)$$)),
 (11, 'Неповнолітній клієнт (тригер)',
      fn_expect_error($$INSERT INTO clients (last_name,first_name,birth_date,phone)
                        VALUES ('Тест','Тест',CURRENT_DATE - INTERVAL '16 years','+380500000001')$$)),
 (12, 'Некоректний e-mail (CHECK)',
      fn_expect_error($$INSERT INTO clients (last_name,first_name,birth_date,phone,email)
                        VALUES ('Тест','Тест','1990-01-01','+380500000002','not-an-email')$$)),
 (13, 'Дубль телефону клієнта (UNIQUE)',
      fn_expect_error($$INSERT INTO clients (last_name,first_name,birth_date,phone)
                        VALUES ('Тест','Тест','1990-01-01','+380501112233')$$)),
 (14, 'Продаж авто, яке вже продане (тригер)',
      fn_expect_error($$INSERT INTO sales (car_id,client_id,manager_id,list_price,payment_type)
                        VALUES (3,1,2,35000,'готівка')$$)),
 (15, 'Продаж авто, зарезервованого іншим клієнтом (тригер)',
      fn_expect_error($$INSERT INTO sales (car_id,client_id,manager_id,list_price,payment_type)
                        VALUES (5,1,2,78500,'готівка')$$)),
 (16, 'Договір без паспорта та ІПН у клієнта (тригер)',
      fn_expect_error($$INSERT INTO sales (car_id,client_id,manager_id,list_price,payment_type)
                        VALUES (1,9,2,32500,'готівка')$$)),
 (17, 'Продаж менеджером, який вже звільнений (тригер)',
      fn_expect_error($$INSERT INTO sales (car_id,client_id,manager_id,sale_date,list_price,payment_type)
                        VALUES (1,1,5,'2026-06-01',32500,'готівка')$$)),
 (18, 'Знижка більша за ціну (CHECK)',
      fn_expect_error($$INSERT INTO sales (car_id,client_id,manager_id,list_price,discount_amount,payment_type)
                        VALUES (1,1,2,32500,40000,'готівка')$$)),
 (19, 'Переплата за договором (тригер)',
      fn_expect_error($$INSERT INTO payments (sale_id,amount,payment_method) VALUES (8,50000,'готівка')$$)),
 (20, 'Видати авто без повної оплати (тригер)',
      fn_expect_error($$UPDATE sales SET status='видано', delivery_date=CURRENT_DATE WHERE sale_id=8$$)),
 (21, 'Статус «видано» без дати видачі (CHECK)',
      fn_expect_error($$UPDATE sales SET status='видано' WHERE sale_id=7$$)),
 (22, 'Підміна авто в діючому договорі (тригер)',
      fn_expect_error($$UPDATE sales SET car_id = 9 WHERE sale_id = 2$$)),
 (23, 'Тест-драйв клієнтом без посвідчення водія (тригер)',
      fn_expect_error($$INSERT INTO test_drives (car_id,client_id,manager_id,start_time,end_time)
                        VALUES (1,9,3,'2026-11-01 10:00','2026-11-01 11:00')$$)),
 (24, 'Тест-драйв проданого авто (тригер)',
      fn_expect_error($$INSERT INTO test_drives (car_id,client_id,manager_id,start_time,end_time)
                        VALUES (3,1,3,'2026-11-01 10:00','2026-11-01 11:00')$$)),
 (25, 'Перетин тест-драйвів одного авто в часі (EXCLUDE)',
      fn_expect_error($$INSERT INTO test_drives (car_id,client_id,manager_id,start_time,end_time)
                        VALUES (2,1,3,'2026-10-28 11:30','2026-10-28 12:30')$$)),
 (26, 'Один менеджер на двох тест-драйвах одночасно (EXCLUDE)',
      fn_expect_error($$INSERT INTO test_drives (car_id,client_id,manager_id,start_time,end_time)
                        VALUES (1,1,4,'2026-10-28 11:30','2026-10-28 12:00')$$)),
 (27, 'Тест-драйв довший за 3 години (CHECK)',
      fn_expect_error($$INSERT INTO test_drives (car_id,client_id,manager_id,start_time,end_time)
                        VALUES (1,1,3,'2026-11-05 09:00','2026-11-05 14:00')$$)),
 (28, 'Бронювання авто, яке вже зарезервоване (тригер)',
      fn_expect_error($$INSERT INTO reservations (car_id,client_id,manager_id,expires_at)
                        VALUES (5,1,3,NOW() + INTERVAL '3 days')$$)),
 (29, 'Бронювання, що закінчується раніше за початок (CHECK)',
      fn_expect_error($$INSERT INTO reservations (car_id,client_id,manager_id,reserved_at,expires_at)
                        VALUES (1,1,3,'2026-11-05','2026-11-01')$$)),
 (30, 'Тип фінансування не збігається зі способом оплати (тригер)',
      fn_expect_error($$INSERT INTO financing_agreements (sale_id,financing_type,financier_name,financed_amount,term_months,interest_rate,monthly_payment)
                        VALUES (7,'кредит','Банк',5000,24,10,250)$$)),
 (31, 'Trade-in: авто не має типу надходження «trade-in» (тригер)',
      fn_expect_error($$INSERT INTO trade_ins (sale_id,car_id,appraised_value,appraised_by)
                        VALUES (7,17,5000,3)$$)),
 (32, 'Гарантія з датою завершення раніше за початок (CHECK)',
      fn_expect_error($$INSERT INTO warranties (sale_id,warranty_type,start_date,end_date)
                        VALUES (7,'розширена','2026-12-01','2026-06-01')$$)),
 (33, 'Видалити марку, до якої прив''язані моделі (FK RESTRICT)',
      fn_expect_error($$DELETE FROM brands WHERE brand_id = 1$$)),
 (34, 'Змінити статус проданого авто (тригер)',
      fn_expect_error($$UPDATE cars SET status = 'в наявності' WHERE car_id = 3$$))
) AS t(n, test, result)
ORDER BY n;
