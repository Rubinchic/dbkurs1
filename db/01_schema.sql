-- СУБД: PostgreSQL

-- =====================================================================
-- Лабораторна робота. Варіант 9 — База даних "Автосалон" (розширена модель)
-- СУБД: PostgreSQL 12+  (використовуються generated columns, btree_gist)
-- Усі грошові суми — в USD.
--
-- Структура файлу:
--   0. Очищення
--   1. Створення таблиць (23 таблиці)
--   2. Індекси
--   3. Функції та тригери (бізнес-правила)
--   4. Наповнення тестовими даними
--   5. Представлення (VIEW)
-- Запити на виведення та перевірка обмежень — у файлі autosalon_queries.sql
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. ОЧИЩЕННЯ (для повторного запуску скрипта)
-- ---------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS btree_gist;   -- потрібне для EXCLUDE (перетини в часі)

DROP VIEW IF EXISTS v_manager_performance, v_sales_report, v_sale_balance,
                    v_car_equipment, v_car_catalog CASCADE;
DROP TABLE IF EXISTS warranties, trade_ins, financing_agreements, payments,
                     sale_services, additional_services, sales, reservations,
                     test_drives, car_price_history, car_photos, car_options,
                     cars, suppliers, colors, trim_options, options,
                     option_categories, trims, car_models, brands,
                     clients, managers CASCADE;
DROP SEQUENCE IF EXISTS seq_contract_number;

-- =====================================================================
-- 1. СТВОРЕННЯ ТАБЛИЦЬ
-- =====================================================================

-- ---------- 1.1 ДОВІДНИКИ ТА КАТАЛОГ ---------------------------------

-- Марки
CREATE TABLE brands (
    brand_id           SERIAL PRIMARY KEY,
    brand_name         VARCHAR(50) NOT NULL UNIQUE,
    country_of_origin  VARCHAR(50) NOT NULL
);

-- Моделі
CREATE TABLE car_models (
    model_id    SERIAL PRIMARY KEY,
    brand_id    INTEGER NOT NULL REFERENCES brands (brand_id)
                ON DELETE RESTRICT ON UPDATE CASCADE,
    model_name  VARCHAR(50) NOT NULL,
    body_type   VARCHAR(30) NOT NULL
                CHECK (body_type IN ('седан', 'хетчбек', 'універсал', 'купе',
                                     'кабріолет', 'позашляховик', 'кросовер',
                                     'мінівен', 'пікап', 'ліфтбек')),
    CONSTRAINT uq_brand_model UNIQUE (brand_id, model_name)
);

-- Комплектації (технічні характеристики + базова ціна каталогу)
CREATE TABLE trims (
    trim_id               SERIAL PRIMARY KEY,
    model_id              INTEGER NOT NULL REFERENCES car_models (model_id)
                          ON DELETE RESTRICT ON UPDATE CASCADE,
    trim_name             VARCHAR(60) NOT NULL,
    fuel_type             VARCHAR(20) NOT NULL
                          CHECK (fuel_type IN ('бензин', 'дизель', 'гібрид',
                                               'електро', 'газ')),
    engine_volume         NUMERIC(3,1) CHECK (engine_volume > 0),   -- літри
    power_hp              SMALLINT NOT NULL CHECK (power_hp > 0),
    transmission_type     VARCHAR(20) NOT NULL
                          CHECK (transmission_type IN ('механічна', 'автоматична',
                                                       'роботизована', 'варіатор')),
    drive_type            VARCHAR(10) NOT NULL
                          CHECK (drive_type IN ('передній', 'задній', 'повний')),
    doors_count           SMALLINT NOT NULL DEFAULT 4 CHECK (doors_count BETWEEN 2 AND 5),
    seats_count           SMALLINT NOT NULL DEFAULT 5 CHECK (seats_count BETWEEN 2 AND 9),
    battery_capacity_kwh  NUMERIC(5,1) CHECK (battery_capacity_kwh > 0),
    base_price            NUMERIC(12,2) NOT NULL CHECK (base_price > 0),
    specs                 JSONB NOT NULL DEFAULT '{}'::jsonb,  -- додаткові характеристики (структура)
    description           TEXT,
    CONSTRAINT uq_model_trim UNIQUE (model_id, trim_name),
    -- електромобіль: немає ДВЗ, обов'язкова батарея; решта — обов'язковий обсяг двигуна
    CONSTRAINT chk_trim_engine_fuel CHECK (
        (fuel_type = 'електро' AND engine_volume IS NULL AND battery_capacity_kwh IS NOT NULL)
        OR (fuel_type <> 'електро' AND engine_volume IS NOT NULL)
    )
);

-- Категорії опцій
CREATE TABLE option_categories (
    category_id    SERIAL PRIMARY KEY,
    category_name  VARCHAR(50) NOT NULL UNIQUE
);

-- Довідник опцій / обладнання
CREATE TABLE options (
    option_id    SERIAL PRIMARY KEY,
    category_id  INTEGER NOT NULL REFERENCES option_categories (category_id)
                 ON DELETE RESTRICT ON UPDATE CASCADE,
    option_name  VARCHAR(100) NOT NULL UNIQUE,
    description  TEXT
);

-- Склад комплектації: що входить стандартно, а що доступно за доплату
CREATE TABLE trim_options (
    trim_id       INTEGER NOT NULL REFERENCES trims (trim_id)
                  ON DELETE CASCADE ON UPDATE CASCADE,
    option_id     INTEGER NOT NULL REFERENCES options (option_id)
                  ON DELETE RESTRICT ON UPDATE CASCADE,
    availability  VARCHAR(10) NOT NULL CHECK (availability IN ('стандарт', 'опція')),
    extra_price   NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (extra_price >= 0),
    PRIMARY KEY (trim_id, option_id),
    CONSTRAINT chk_standard_free CHECK (availability = 'опція' OR extra_price = 0)
);

-- Кольори кузова
CREATE TABLE colors (
    color_id    SERIAL PRIMARY KEY,
    color_name  VARCHAR(30) NOT NULL UNIQUE,
    paint_type  VARCHAR(20) NOT NULL
                CHECK (paint_type IN ('звичайний', 'металік', 'перламутр', 'матовий'))
);

-- Постачальники авто
CREATE TABLE suppliers (
    supplier_id    SERIAL PRIMARY KEY,
    supplier_name  VARCHAR(100) NOT NULL UNIQUE,
    supplier_type  VARCHAR(30) NOT NULL
                   CHECK (supplier_type IN ('офіційний імпортер', 'дилер', 'аукціон',
                                            'приватна особа', 'виробник')),
    phone          VARCHAR(20) CHECK (phone ~ '^\+?[0-9]{10,15}$'),
    email          VARCHAR(100) CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    city           VARCHAR(60)
);

-- ---------- 1.2 АВТОМОБІЛІ -------------------------------------------

-- Конкретні автомобілі на складі (екземпляри)
CREATE TABLE cars (
    car_id               SERIAL PRIMARY KEY,
    trim_id              INTEGER NOT NULL REFERENCES trims (trim_id)
                         ON DELETE RESTRICT ON UPDATE CASCADE,
    supplier_id          INTEGER REFERENCES suppliers (supplier_id)
                         ON DELETE RESTRICT ON UPDATE CASCADE,
    color_id             INTEGER NOT NULL REFERENCES colors (color_id)
                         ON DELETE RESTRICT ON UPDATE CASCADE,
    vin_code             VARCHAR(17) NOT NULL UNIQUE
                         CHECK (vin_code ~ '^[A-HJ-NPR-Z0-9]{17}$'),   -- літери I, O, Q у VIN заборонені
    registration_number  VARCHAR(10) UNIQUE
                         CHECK (registration_number ~ '^[A-Z]{2}[0-9]{4}[A-Z]{2}$'),
    manufacture_year     SMALLINT NOT NULL CHECK (manufacture_year BETWEEN 1990 AND 2100),
    car_condition        VARCHAR(10) NOT NULL CHECK (car_condition IN ('новий', 'вживаний')),
    mileage              INTEGER NOT NULL DEFAULT 0 CHECK (mileage >= 0),
    owners_count         SMALLINT NOT NULL DEFAULT 0 CHECK (owners_count >= 0),
    had_accident         BOOLEAN NOT NULL DEFAULT FALSE,
    interior             VARCHAR(20)
                         CHECK (interior IN ('тканина', 'шкіра', 'екошкіра', 'алькантара')),
    acquisition_type     VARCHAR(20) NOT NULL DEFAULT 'закупівля'
                         CHECK (acquisition_type IN ('закупівля', 'trade-in', 'викуп')),
    arrival_date         DATE NOT NULL DEFAULT CURRENT_DATE,
    purchase_price       NUMERIC(12,2) NOT NULL CHECK (purchase_price > 0),  -- собівартість
    price                NUMERIC(12,2) NOT NULL CHECK (price > 0),           -- поточна ціна пропозиції
    status               VARCHAR(20) NOT NULL DEFAULT 'в наявності'
                         CHECK (status IN ('в наявності', 'резерв', 'продано', 'знято з продажу')),
    title                VARCHAR(150),     -- заголовок оголошення
    description          TEXT,             -- опис авто
    -- новий авто: 0 власників, мінімальний пробіг (доставка), без ДТП; вживаний — є власники
    CONSTRAINT chk_car_condition CHECK (
        (car_condition = 'новий' AND owners_count = 0 AND mileage <= 500 AND had_accident = FALSE)
        OR (car_condition = 'вживаний' AND owners_count >= 1)
    )
);

-- Опції, фактично встановлені на конкретному авто
CREATE TABLE car_options (
    car_id           INTEGER NOT NULL REFERENCES cars (car_id)
                     ON DELETE CASCADE ON UPDATE CASCADE,
    option_id        INTEGER NOT NULL REFERENCES options (option_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    installed_price  NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (installed_price >= 0),
    PRIMARY KEY (car_id, option_id)
);

-- Фотографії авто
CREATE TABLE car_photos (
    photo_id    SERIAL PRIMARY KEY,
    car_id      INTEGER NOT NULL REFERENCES cars (car_id)
                ON DELETE CASCADE ON UPDATE CASCADE,
    photo_url   VARCHAR(300) NOT NULL,
    caption     VARCHAR(100),
    is_main     BOOLEAN NOT NULL DEFAULT FALSE,
    sort_order  SMALLINT NOT NULL DEFAULT 0 CHECK (sort_order >= 0)
);

-- Історія зміни цін (заповнюється тригером)
CREATE TABLE car_price_history (
    history_id  SERIAL PRIMARY KEY,
    car_id      INTEGER NOT NULL REFERENCES cars (car_id)
                ON DELETE CASCADE ON UPDATE CASCADE,
    old_price   NUMERIC(12,2) CHECK (old_price > 0),
    new_price   NUMERIC(12,2) NOT NULL CHECK (new_price > 0),
    changed_at  TIMESTAMP NOT NULL DEFAULT NOW()
);

-- ---------- 1.3 ЛЮДИ -------------------------------------------------

-- Клієнти
CREATE TABLE clients (
    client_id          SERIAL PRIMARY KEY,
    last_name          VARCHAR(50) NOT NULL,
    first_name         VARCHAR(50) NOT NULL,
    middle_name        VARCHAR(50),
    birth_date         DATE NOT NULL,
    phone              VARCHAR(20) NOT NULL UNIQUE CHECK (phone ~ '^\+?[0-9]{10,15}$'),
    email              VARCHAR(100) UNIQUE CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    passport_number    VARCHAR(20) UNIQUE
                       CHECK (passport_number ~ '^([A-ZА-ЯІЇЄҐ]{2}[0-9]{6}|[0-9]{9})$'),
    tax_id             VARCHAR(10) UNIQUE CHECK (tax_id ~ '^[0-9]{10}$'),
    driver_license     VARCHAR(20) UNIQUE
                       CHECK (driver_license ~ '^[A-ZА-ЯІЇЄҐ]{3}[0-9]{6}$'),
    city               VARCHAR(60),
    address            VARCHAR(150),
    registration_date  DATE NOT NULL DEFAULT CURRENT_DATE,
    marketing_consent  BOOLEAN NOT NULL DEFAULT FALSE,
    notes              TEXT
);

-- Менеджери
CREATE TABLE managers (
    manager_id       SERIAL PRIMARY KEY,
    last_name        VARCHAR(50) NOT NULL,
    first_name       VARCHAR(50) NOT NULL,
    middle_name      VARCHAR(50),
    job_title        VARCHAR(30) NOT NULL DEFAULT 'менеджер з продажу'
                     CHECK (job_title IN ('менеджер з продажу', 'старший менеджер',
                                          'керівник відділу')),
    supervisor_id    INTEGER REFERENCES managers (manager_id)
                     ON DELETE SET NULL ON UPDATE CASCADE,
    phone            VARCHAR(20) NOT NULL UNIQUE CHECK (phone ~ '^\+?[0-9]{10,15}$'),
    email            VARCHAR(100) NOT NULL UNIQUE
                     CHECK (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
    hire_date        DATE NOT NULL,
    fire_date        DATE,
    salary           NUMERIC(10,2) NOT NULL CHECK (salary > 0),
    commission_rate  NUMERIC(4,2) NOT NULL DEFAULT 1.00
                     CHECK (commission_rate BETWEEN 0 AND 20),     -- % від суми продажу
    CONSTRAINT chk_fire_after_hire CHECK (fire_date IS NULL OR fire_date >= hire_date),
    CONSTRAINT chk_not_self_supervisor CHECK (supervisor_id IS NULL OR supervisor_id <> manager_id)
);

-- ---------- 1.4 ПЕРЕДПРОДАЖНА ПІДГОТОВКА ------------------------------

-- Тест-драйви
CREATE TABLE test_drives (
    test_drive_id  SERIAL PRIMARY KEY,
    car_id         INTEGER NOT NULL REFERENCES cars (car_id)
                   ON DELETE RESTRICT ON UPDATE CASCADE,
    client_id      INTEGER NOT NULL REFERENCES clients (client_id)
                   ON DELETE RESTRICT ON UPDATE CASCADE,
    manager_id     INTEGER NOT NULL REFERENCES managers (manager_id)
                   ON DELETE RESTRICT ON UPDATE CASCADE,
    start_time     TIMESTAMP NOT NULL,
    end_time       TIMESTAMP NOT NULL,
    status         VARCHAR(20) NOT NULL DEFAULT 'заплановано'
                   CHECK (status IN ('заплановано', 'проведено', 'скасовано',
                                     'клієнт не прийшов')),
    feedback       TEXT,
    CONSTRAINT chk_td_time CHECK (end_time > start_time
                                  AND end_time - start_time <= INTERVAL '3 hours'),
    -- одне авто / один менеджер не можуть бути на двох тест-драйвах одночасно
    CONSTRAINT excl_td_car EXCLUDE USING gist
        (car_id WITH =, tsrange(start_time, end_time) WITH &&)
        WHERE (status IN ('заплановано', 'проведено')),
    CONSTRAINT excl_td_manager EXCLUDE USING gist
        (manager_id WITH =, tsrange(start_time, end_time) WITH &&)
        WHERE (status IN ('заплановано', 'проведено'))
);

-- Бронювання авто
CREATE TABLE reservations (
    reservation_id  SERIAL PRIMARY KEY,
    car_id          INTEGER NOT NULL REFERENCES cars (car_id)
                    ON DELETE RESTRICT ON UPDATE CASCADE,
    client_id       INTEGER NOT NULL REFERENCES clients (client_id)
                    ON DELETE RESTRICT ON UPDATE CASCADE,
    manager_id      INTEGER NOT NULL REFERENCES managers (manager_id)
                    ON DELETE RESTRICT ON UPDATE CASCADE,
    reserved_at     TIMESTAMP NOT NULL DEFAULT NOW(),
    expires_at      TIMESTAMP NOT NULL,
    deposit_amount  NUMERIC(10,2) NOT NULL DEFAULT 0 CHECK (deposit_amount >= 0),
    status          VARCHAR(20) NOT NULL DEFAULT 'активне'
                    CHECK (status IN ('активне', 'скасоване', 'прострочене', 'оформлено')),
    CONSTRAINT chk_reservation_period CHECK (expires_at > reserved_at)
);

-- ---------- 1.5 ПРОДАЖІ ----------------------------------------------

CREATE SEQUENCE seq_contract_number START 1;

-- Продажі (договори купівлі-продажу)
CREATE TABLE sales (
    sale_id          SERIAL PRIMARY KEY,
    contract_number  VARCHAR(20) NOT NULL UNIQUE,        -- формується тригером: SA-2026-00001
    car_id           INTEGER NOT NULL UNIQUE              -- авто продається один раз
                     REFERENCES cars (car_id) ON DELETE RESTRICT ON UPDATE CASCADE,
    client_id        INTEGER NOT NULL REFERENCES clients (client_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    manager_id       INTEGER NOT NULL REFERENCES managers (manager_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    sale_date        DATE NOT NULL DEFAULT CURRENT_DATE,
    list_price       NUMERIC(12,2) NOT NULL CHECK (list_price > 0),     -- ціна за прайсом на дату продажу
    discount_amount  NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
    sale_price       NUMERIC(12,2) GENERATED ALWAYS AS (list_price - discount_amount) STORED,
    payment_type     VARCHAR(20) NOT NULL
                     CHECK (payment_type IN ('готівка', 'безготівковий', 'кредит', 'лізинг')),
    status           VARCHAR(20) NOT NULL DEFAULT 'оформлено'
                     CHECK (status IN ('оформлено', 'оплачено', 'видано')),
    delivery_date    DATE,
    notes            TEXT,
    CONSTRAINT chk_discount_lt_price CHECK (discount_amount < list_price),
    CONSTRAINT chk_delivery_date CHECK (delivery_date IS NULL OR delivery_date >= sale_date),
    CONSTRAINT chk_status_delivery CHECK ((status = 'видано') = (delivery_date IS NOT NULL))
);

-- Каталог додаткових послуг та обладнання
CREATE TABLE additional_services (
    service_id    SERIAL PRIMARY KEY,
    service_name  VARCHAR(100) NOT NULL UNIQUE,
    category      VARCHAR(30) NOT NULL
                  CHECK (category IN ('страхування', 'обладнання', 'обслуговування',
                                      'оформлення документів')),
    price         NUMERIC(10,2) NOT NULL CHECK (price >= 0),
    description   TEXT
);

-- Додаткові послуги, продані разом з авто
CREATE TABLE sale_services (
    sale_id     INTEGER NOT NULL REFERENCES sales (sale_id)
                ON DELETE CASCADE ON UPDATE CASCADE,
    service_id  INTEGER NOT NULL REFERENCES additional_services (service_id)
                ON DELETE RESTRICT ON UPDATE CASCADE,
    quantity    SMALLINT NOT NULL DEFAULT 1 CHECK (quantity > 0),
    unit_price  NUMERIC(10,2) NOT NULL CHECK (unit_price >= 0),
    PRIMARY KEY (sale_id, service_id)
);

-- Платежі за договором
CREATE TABLE payments (
    payment_id       SERIAL PRIMARY KEY,
    sale_id          INTEGER NOT NULL REFERENCES sales (sale_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    payment_date     DATE NOT NULL DEFAULT CURRENT_DATE,
    amount           NUMERIC(12,2) NOT NULL CHECK (amount > 0),
    payment_method   VARCHAR(30) NOT NULL
                     CHECK (payment_method IN ('готівка', 'банківська картка',
                                               'безготівковий переказ', 'кредитні кошти',
                                               'залік trade-in', 'залік завдатку')),
    document_number  VARCHAR(30),
    notes            VARCHAR(200)
);

-- Договори кредиту / лізингу
CREATE TABLE financing_agreements (
    financing_id     SERIAL PRIMARY KEY,
    sale_id          INTEGER NOT NULL UNIQUE REFERENCES sales (sale_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    financing_type   VARCHAR(10) NOT NULL CHECK (financing_type IN ('кредит', 'лізинг')),
    financier_name   VARCHAR(100) NOT NULL,
    financed_amount  NUMERIC(12,2) NOT NULL CHECK (financed_amount > 0),
    down_payment     NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (down_payment >= 0),
    term_months      SMALLINT NOT NULL CHECK (term_months BETWEEN 6 AND 120),
    interest_rate    NUMERIC(5,2) NOT NULL CHECK (interest_rate BETWEEN 0 AND 100),
    monthly_payment  NUMERIC(10,2) NOT NULL CHECK (monthly_payment > 0),
    agreement_date   DATE NOT NULL DEFAULT CURRENT_DATE,
    status           VARCHAR(20) NOT NULL DEFAULT 'на розгляді'
                     CHECK (status IN ('на розгляді', 'схвалено', 'відхилено',
                                       'діючий', 'закрито'))
);

-- Trade-in: авто клієнта, прийняте в залік
CREATE TABLE trade_ins (
    trade_in_id      SERIAL PRIMARY KEY,
    sale_id          INTEGER NOT NULL UNIQUE REFERENCES sales (sale_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    car_id           INTEGER NOT NULL UNIQUE REFERENCES cars (car_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,   -- прийняте авто потрапляє на склад
    appraised_value  NUMERIC(12,2) NOT NULL CHECK (appraised_value > 0),
    appraisal_date   DATE NOT NULL DEFAULT CURRENT_DATE,
    appraised_by     INTEGER NOT NULL REFERENCES managers (manager_id)
                     ON DELETE RESTRICT ON UPDATE CASCADE,
    notes            TEXT
);

-- Гарантії
CREATE TABLE warranties (
    warranty_id    SERIAL PRIMARY KEY,
    sale_id        INTEGER NOT NULL REFERENCES sales (sale_id)
                   ON DELETE RESTRICT ON UPDATE CASCADE,
    warranty_type  VARCHAR(20) NOT NULL
                   CHECK (warranty_type IN ('заводська', 'дилерська', 'розширена')),
    start_date     DATE NOT NULL,
    end_date       DATE NOT NULL,
    mileage_limit  INTEGER CHECK (mileage_limit > 0),    -- NULL = без обмеження пробігу
    terms          TEXT,
    CONSTRAINT chk_warranty_period CHECK (end_date > start_date),
    CONSTRAINT uq_sale_warranty_type UNIQUE (sale_id, warranty_type)
);

-- =====================================================================
-- 2. ІНДЕКСИ
-- =====================================================================
CREATE INDEX idx_car_models_brand     ON car_models (brand_id);
CREATE INDEX idx_trims_model          ON trims (model_id);
CREATE INDEX idx_trims_specs          ON trims USING gin (specs);
CREATE INDEX idx_options_category     ON options (category_id);
CREATE INDEX idx_trim_options_option  ON trim_options (option_id);
CREATE INDEX idx_cars_trim            ON cars (trim_id);
CREATE INDEX idx_cars_status          ON cars (status);
CREATE INDEX idx_cars_price           ON cars (price);
CREATE INDEX idx_car_options_option   ON car_options (option_id);
CREATE INDEX idx_car_photos_car       ON car_photos (car_id);
CREATE INDEX idx_price_history_car    ON car_price_history (car_id);
CREATE INDEX idx_test_drives_client   ON test_drives (client_id);
CREATE INDEX idx_reservations_client  ON reservations (client_id);
CREATE INDEX idx_sales_client         ON sales (client_id);
CREATE INDEX idx_sales_manager        ON sales (manager_id);
CREATE INDEX idx_sales_date           ON sales (sale_date);
CREATE INDEX idx_payments_sale        ON payments (sale_id);
CREATE INDEX idx_clients_last_name    ON clients (last_name);

-- Лише одна активна бронь на одне авто
CREATE UNIQUE INDEX uq_active_reservation ON reservations (car_id) WHERE status = 'активне';
-- Лише одне головне фото на одне авто
CREATE UNIQUE INDEX uq_main_photo ON car_photos (car_id) WHERE is_main;

-- Коментарі до таблиць
COMMENT ON TABLE brands               IS 'Марки автомобілів';
COMMENT ON TABLE car_models           IS 'Моделі автомобілів';
COMMENT ON TABLE trims                IS 'Комплектації: технічні характеристики та базова ціна';
COMMENT ON TABLE option_categories    IS 'Категорії опцій';
COMMENT ON TABLE options              IS 'Довідник опцій та обладнання';
COMMENT ON TABLE trim_options         IS 'Склад комплектації: стандарт / опція за доплату';
COMMENT ON TABLE colors               IS 'Кольори кузова';
COMMENT ON TABLE suppliers            IS 'Постачальники автомобілів';
COMMENT ON TABLE cars                 IS 'Конкретні автомобілі на складі автосалону';
COMMENT ON TABLE car_options          IS 'Опції, встановлені на конкретному авто';
COMMENT ON TABLE car_photos           IS 'Фотографії авто';
COMMENT ON TABLE car_price_history    IS 'Історія зміни цін (веде тригер)';
COMMENT ON TABLE clients              IS 'Клієнти автосалону';
COMMENT ON TABLE managers             IS 'Менеджери з продажу';
COMMENT ON TABLE test_drives          IS 'Тест-драйви';
COMMENT ON TABLE reservations         IS 'Бронювання авто із завдатком';
COMMENT ON TABLE sales                IS 'Продажі (договори купівлі-продажу)';
COMMENT ON TABLE additional_services  IS 'Каталог додаткових послуг та обладнання';
COMMENT ON TABLE sale_services        IS 'Додаткові послуги в договорі';
COMMENT ON TABLE payments             IS 'Платежі за договором';
COMMENT ON TABLE financing_agreements IS 'Кредит / лізинг';
COMMENT ON TABLE trade_ins            IS 'Авто клієнта, прийняте в залік (trade-in)';
COMMENT ON TABLE warranties           IS 'Гарантії на проданий автомобіль';

-- =====================================================================
-- 3. ФУНКЦІЇ ТА ТРИГЕРИ (бізнес-правила)
-- =====================================================================

-- 3.0 Допоміжні функції розрахунку по договору
CREATE OR REPLACE FUNCTION fn_sale_services_total(p_sale_id INTEGER) RETURNS NUMERIC AS $$
    SELECT COALESCE(SUM(quantity * unit_price), 0) FROM sale_services WHERE sale_id = p_sale_id;
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_sale_paid(p_sale_id INTEGER) RETURNS NUMERIC AS $$
    SELECT COALESCE(SUM(amount), 0) FROM payments WHERE sale_id = p_sale_id;
$$ LANGUAGE sql STABLE;

CREATE OR REPLACE FUNCTION fn_sale_total_due(p_sale_id INTEGER) RETURNS NUMERIC AS $$
    SELECT (SELECT sale_price FROM sales WHERE sale_id = p_sale_id)
           + fn_sale_services_total(p_sale_id);
$$ LANGUAGE sql STABLE;

-- 3.1 Автомобілі: перевірка року випуску, заборона "воскресіння" проданого авто
CREATE OR REPLACE FUNCTION fn_cars_validate() RETURNS trigger AS $$
BEGIN
    IF NEW.manufacture_year > EXTRACT(YEAR FROM CURRENT_DATE)::INT + 1 THEN
        RAISE EXCEPTION 'Рік випуску % не може бути пізнішим за %',
            NEW.manufacture_year, EXTRACT(YEAR FROM CURRENT_DATE)::INT + 1;
    END IF;
    IF TG_OP = 'UPDATE' AND OLD.status = 'продано' AND NEW.status <> 'продано' THEN
        RAISE EXCEPTION 'Статус проданого авто % змінювати заборонено', OLD.car_id;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_cars_validate
    BEFORE INSERT OR UPDATE ON cars
    FOR EACH ROW EXECUTE FUNCTION fn_cars_validate();

-- 3.2 Автомобілі: журнал змін ціни
CREATE OR REPLACE FUNCTION fn_cars_price_log() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO car_price_history (car_id, old_price, new_price)
        VALUES (NEW.car_id, NULL, NEW.price);
    ELSIF NEW.price IS DISTINCT FROM OLD.price THEN
        INSERT INTO car_price_history (car_id, old_price, new_price)
        VALUES (NEW.car_id, OLD.price, NEW.price);
    END IF;
    RETURN NULL;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_cars_price_log
    AFTER INSERT OR UPDATE OF price ON cars
    FOR EACH ROW EXECUTE FUNCTION fn_cars_price_log();

-- 3.3 Опція, що встановлюється на авто, має бути доступна для його комплектації за доплату
CREATE OR REPLACE FUNCTION fn_car_options_check() RETURNS trigger AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM cars c
        JOIN trim_options tro ON tro.trim_id = c.trim_id
        WHERE c.car_id = NEW.car_id
          AND tro.option_id = NEW.option_id
          AND tro.availability = 'опція'
    ) THEN
        RAISE EXCEPTION 'Опція % недоступна як додаткова для комплектації авто %',
            NEW.option_id, NEW.car_id;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_car_options_check
    BEFORE INSERT OR UPDATE ON car_options
    FOR EACH ROW EXECUTE FUNCTION fn_car_options_check();

-- 3.4 Клієнти: повнолітній
CREATE OR REPLACE FUNCTION fn_clients_validate() RETURNS trigger AS $$
BEGIN
    IF NEW.birth_date > CURRENT_DATE - INTERVAL '18 years' THEN
        RAISE EXCEPTION 'Клієнт має бути повнолітнім (дата народження %)', NEW.birth_date;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_clients_validate
    BEFORE INSERT OR UPDATE OF birth_date ON clients
    FOR EACH ROW EXECUTE FUNCTION fn_clients_validate();

-- 3.5 Тест-драйв: авто не продане, у клієнта є посвідчення водія
CREATE OR REPLACE FUNCTION fn_test_drives_check() RETURNS trigger AS $$
DECLARE
    v_status  TEXT;
    v_license TEXT;
BEGIN
    IF NEW.status = 'заплановано' THEN
        SELECT status INTO v_status FROM cars WHERE car_id = NEW.car_id;
        IF v_status IN ('продано', 'знято з продажу') THEN
            RAISE EXCEPTION 'Тест-драйв неможливий: авто % має статус «%»', NEW.car_id, v_status;
        END IF;
        SELECT driver_license INTO v_license FROM clients WHERE client_id = NEW.client_id;
        IF v_license IS NULL THEN
            RAISE EXCEPTION 'Тест-драйв неможливий: у клієнта % немає посвідчення водія', NEW.client_id;
        END IF;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_test_drives_check
    BEFORE INSERT OR UPDATE ON test_drives
    FOR EACH ROW EXECUTE FUNCTION fn_test_drives_check();

-- 3.6 Бронювання: бронювати можна лише вільне авто; статус авто синхронізується
CREATE OR REPLACE FUNCTION fn_reservations_before() RETURNS trigger AS $$
DECLARE
    v_status TEXT;
BEGIN
    IF NEW.status = 'активне' AND (TG_OP = 'INSERT' OR OLD.status <> 'активне') THEN
        SELECT status INTO v_status FROM cars WHERE car_id = NEW.car_id;
        IF v_status <> 'в наявності' THEN
            RAISE EXCEPTION 'Авто % неможливо забронювати: статус «%»', NEW.car_id, v_status;
        END IF;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_reservations_before
    BEFORE INSERT OR UPDATE ON reservations
    FOR EACH ROW EXECUTE FUNCTION fn_reservations_before();

CREATE OR REPLACE FUNCTION fn_reservations_after() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'INSERT' AND NEW.status = 'активне' THEN
        UPDATE cars SET status = 'резерв' WHERE car_id = NEW.car_id;
    ELSIF TG_OP = 'UPDATE' AND OLD.status = 'активне'
          AND NEW.status IN ('скасоване', 'прострочене') THEN
        UPDATE cars SET status = 'в наявності'
        WHERE car_id = NEW.car_id AND status = 'резерв';
    END IF;
    RETURN NULL;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_reservations_after
    AFTER INSERT OR UPDATE ON reservations
    FOR EACH ROW EXECUTE FUNCTION fn_reservations_after();

-- 3.7 Продажі: перед оформленням
CREATE OR REPLACE FUNCTION fn_sales_before_insert() RETURNS trigger AS $$
DECLARE
    v_car        cars%ROWTYPE;
    v_cl         clients%ROWTYPE;
    v_mg         managers%ROWTYPE;
    v_res_client INTEGER;
BEGIN
    SELECT * INTO v_car FROM cars WHERE car_id = NEW.car_id FOR UPDATE;
    IF v_car.status NOT IN ('в наявності', 'резерв') THEN
        RAISE EXCEPTION 'Авто % недоступне для продажу (статус «%»)', NEW.car_id, v_car.status;
    END IF;
    IF v_car.status = 'резерв' THEN
        SELECT client_id INTO v_res_client
        FROM reservations WHERE car_id = NEW.car_id AND status = 'активне';
        IF v_res_client IS NOT NULL AND v_res_client <> NEW.client_id THEN
            RAISE EXCEPTION 'Авто % зарезервоване іншим клієнтом', NEW.car_id;
        END IF;
    END IF;

    SELECT * INTO v_cl FROM clients WHERE client_id = NEW.client_id;
    IF v_cl.passport_number IS NULL OR v_cl.tax_id IS NULL THEN
        RAISE EXCEPTION 'Для оформлення договору у клієнта % мають бути вказані паспорт та ІПН',
            NEW.client_id;
    END IF;

    SELECT * INTO v_mg FROM managers WHERE manager_id = NEW.manager_id;
    IF NEW.sale_date < v_mg.hire_date
       OR (v_mg.fire_date IS NOT NULL AND NEW.sale_date > v_mg.fire_date) THEN
        RAISE EXCEPTION 'Менеджер % не працював у салоні на дату %', NEW.manager_id, NEW.sale_date;
    END IF;

    IF NEW.list_price IS NULL THEN
        NEW.list_price := v_car.price;
    END IF;
    IF NEW.contract_number IS NULL THEN
        NEW.contract_number := 'SA-' || to_char(NEW.sale_date, 'YYYY') || '-'
                               || lpad(nextval('seq_contract_number')::TEXT, 5, '0');
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_sales_before_insert
    BEFORE INSERT ON sales
    FOR EACH ROW EXECUTE FUNCTION fn_sales_before_insert();

-- 3.8 Продажі: після оформлення авто стає «продано», бронь — «оформлено»
CREATE OR REPLACE FUNCTION fn_sales_after_insert() RETURNS trigger AS $$
BEGIN
    UPDATE cars SET status = 'продано' WHERE car_id = NEW.car_id;
    UPDATE reservations SET status = 'оформлено'
    WHERE car_id = NEW.car_id AND status = 'активне';
    RETURN NULL;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_sales_after_insert
    AFTER INSERT ON sales
    FOR EACH ROW EXECUTE FUNCTION fn_sales_after_insert();

-- 3.9 Продажі: зміна статусу — «оплачено» / «видано» лише за повної оплати
CREATE OR REPLACE FUNCTION fn_sales_before_update() RETURNS trigger AS $$
DECLARE
    v_due NUMERIC;
BEGIN
    IF NEW.car_id <> OLD.car_id THEN
        RAISE EXCEPTION 'Змінювати авто в договорі % заборонено', OLD.contract_number;
    END IF;
    IF NEW.status IN ('оплачено', 'видано') THEN
        v_due := (NEW.list_price - NEW.discount_amount) + fn_sale_services_total(NEW.sale_id);
        IF fn_sale_paid(NEW.sale_id) < v_due THEN
            RAISE EXCEPTION 'Договір %: сплачено % з %, статус «%» неможливий',
                NEW.contract_number, fn_sale_paid(NEW.sale_id), v_due, NEW.status;
        END IF;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_sales_before_update
    BEFORE UPDATE ON sales
    FOR EACH ROW EXECUTE FUNCTION fn_sales_before_update();

-- 3.10 Платежі: сума платежів не може перевищувати суму договору
CREATE OR REPLACE FUNCTION fn_payments_check() RETURNS trigger AS $$
DECLARE
    v_due  NUMERIC := fn_sale_total_due(NEW.sale_id);
    v_paid NUMERIC;
BEGIN
    SELECT COALESCE(SUM(amount), 0) INTO v_paid
    FROM payments
    WHERE sale_id = NEW.sale_id AND payment_id IS DISTINCT FROM NEW.payment_id;
    IF v_paid + NEW.amount > v_due THEN
        RAISE EXCEPTION 'Переплата за договором %: до сплати %, вже сплачено %, платіж %',
            NEW.sale_id, v_due, v_paid, NEW.amount;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_payments_check
    BEFORE INSERT OR UPDATE ON payments
    FOR EACH ROW EXECUTE FUNCTION fn_payments_check();

-- 3.11 Кредит / лізинг: тип збігається зі способом оплати, сума не більша за ціну
CREATE OR REPLACE FUNCTION fn_financing_check() RETURNS trigger AS $$
DECLARE
    v_type  TEXT;
    v_price NUMERIC;
BEGIN
    SELECT payment_type, sale_price INTO v_type, v_price FROM sales WHERE sale_id = NEW.sale_id;
    IF v_type <> NEW.financing_type THEN
        RAISE EXCEPTION 'Тип фінансування «%» не відповідає способу оплати в договорі «%»',
            NEW.financing_type, v_type;
    END IF;
    IF NEW.financed_amount > v_price THEN
        RAISE EXCEPTION 'Сума фінансування % перевищує ціну авто %', NEW.financed_amount, v_price;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_financing_check
    BEFORE INSERT OR UPDATE ON financing_agreements
    FOR EACH ROW EXECUTE FUNCTION fn_financing_check();

-- 3.12 Trade-in: прийняте авто — не те саме, що купується, і має тип надходження trade-in
CREATE OR REPLACE FUNCTION fn_trade_in_check() RETURNS trigger AS $$
DECLARE
    v_sale_car INTEGER;
    v_acq      TEXT;
BEGIN
    SELECT car_id INTO v_sale_car FROM sales WHERE sale_id = NEW.sale_id;
    IF NEW.car_id = v_sale_car THEN
        RAISE EXCEPTION 'Авто в trade-in не може збігатися з авто, що купується';
    END IF;
    SELECT acquisition_type INTO v_acq FROM cars WHERE car_id = NEW.car_id;
    IF v_acq <> 'trade-in' THEN
        RAISE EXCEPTION 'Авто % має тип надходження «%», очікується «trade-in»', NEW.car_id, v_acq;
    END IF;
    RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_trade_in_check
    BEFORE INSERT OR UPDATE ON trade_ins
    FOR EACH ROW EXECUTE FUNCTION fn_trade_in_check();

-- =====================================================================
-- 4. НАПОВНЕННЯ ТЕСТОВИМИ ДАНИМИ
-- =====================================================================

-- 4.1 Марки
INSERT INTO brands (brand_name, country_of_origin) VALUES
('Toyota',      'Японія'),
('BMW',         'Німеччина'),
('Hyundai',     'Південна Корея'),
('Skoda',       'Чехія'),
('Tesla',       'США'),
('Volkswagen',  'Німеччина');

-- 4.2 Моделі
INSERT INTO car_models (brand_id, model_name, body_type) VALUES
(1, 'Camry',     'седан'),          -- 1
(1, 'RAV4',      'кросовер'),       -- 2
(2, 'X5',        'позашляховик'),   -- 3
(2, '3 Series',  'седан'),          -- 4
(3, 'Tucson',    'кросовер'),       -- 5
(3, 'Elantra',   'седан'),          -- 6
(4, 'Octavia',   'універсал'),      -- 7
(5, 'Model 3',   'седан'),          -- 8
(6, 'Golf',      'хетчбек'),        -- 9
(6, 'Tiguan',    'кросовер');       -- 10

-- 4.3 Категорії опцій
INSERT INTO option_categories (category_name) VALUES
('Безпека'),               -- 1
('Комфорт'),               -- 2
('Мультимедіа'),           -- 3
('Зовнішній вигляд'),      -- 4
('Оптика та освітлення'),  -- 5
('Допомога водієві');      -- 6

-- 4.4 Опції
INSERT INTO options (category_id, option_name, description) VALUES
(1, 'Подушки безпеки (фронтальні та бічні)',  'Комплект з 6 подушок безпеки'),
(1, 'Система стабілізації ESP',                'Курсова стійкість автомобіля'),
(1, 'Антиблокувальна система ABS',             'Запобігає блокуванню коліс при гальмуванні'),
(1, 'Контроль тиску в шинах',                  'Датчики тиску в кожній шині'),
(2, 'Кондиціонер',                             'Однозонний кондиціонер'),
(2, 'Двозонний клімат-контроль',               'Незалежне налаштування температури для водія та пасажира'),
(2, 'Підігрів передніх сидінь',                'Триступеневий підігрів'),
(2, 'Шкіряний салон',                          'Обшивка сидінь натуральною шкірою'),
(2, 'Електрорегулювання сидінь із памʼяттю',   'Збереження положення сидіння водія'),
(2, 'Панорамний люк',                          'Скляний дах з електроприводом'),
(2, 'Безключовий доступ',                      'Keyless Entry та запуск кнопкою'),
(2, 'Підігрів керма',                          'Електропідігрів рульового колеса'),
(2, 'Електропривід багажника',                 'Відкриття дверей багажника без дотику'),
(3, 'Мультимедійна система 8 дюймів',          'Сенсорний екран 8"'),
(3, 'Мультимедійна система 12 дюймів',         'Сенсорний екран 12" з навігацією'),
(3, 'Apple CarPlay / Android Auto',            'Інтеграція зі смартфоном'),
(3, 'Аудіосистема Premium',                    'Аудіосистема преміум-класу з сабвуфером'),
(3, 'Бездротова зарядка телефону',             'Qi-зарядна панель'),
(4, 'Литі диски 17 дюймів',                    'Легкосплавні диски R17'),
(4, 'Литі диски 19 дюймів',                    'Легкосплавні диски R19'),
(4, 'Тоновані задні стекла',                   'Заводське тонування'),
(4, 'Фаркоп знімний',                          'Тягово-зчіпний пристрій'),
(5, 'LED-фари',                                'Світлодіодна головна оптика'),
(5, 'Адаптивне освітлення',                    'Фари, що повертаються за кермом'),
(5, 'Протитуманні фари',                       'Передні протитуманні фари'),
(6, 'Камера заднього огляду',                  'Допомога при паркуванні'),
(6, 'Парктронік передній і задній',            'Датчики паркування'),
(6, 'Адаптивний круїз-контроль',               'Підтримка дистанції до авто попереду'),
(6, 'Система утримання смуги руху',            'Корекція траєкторії'),
(6, 'Автоматичне екстрене гальмування',        'Система запобігання зіткненню'),
(4, 'M Sport пакет',                           'Спортивний обвіс, диски та підвіска');

-- 4.5 Кольори
INSERT INTO colors (color_name, paint_type) VALUES
('Білий',          'звичайний'),   -- 1
('Чорний',         'металік'),     -- 2
('Сірий',          'металік'),     -- 3
('Сріблястий',     'металік'),     -- 4
('Синій',          'металік'),     -- 5
('Червоний',       'перламутр'),   -- 6
('Зелений',        'металік'),     -- 7
('Сірий матовий',  'матовий');     -- 8

-- 4.6 Постачальники
INSERT INTO suppliers (supplier_name, supplier_type, phone, email, city) VALUES
('Тойота Мотор Україна',      'офіційний імпортер', '+380442001001', 'orders@toyota-ua.example.com',  'Київ'),
('БМВ Груп Україна',          'офіційний імпортер', '+380442001002', 'orders@bmw-ua.example.com',     'Київ'),
('Хюндай Мотор Україна',      'офіційний імпортер', '+380442001003', 'orders@hyundai-ua.example.com', 'Київ'),
('Авто-Груп Європа',          'дилер',              '+380442001004', 'sales@autogroup.example.com',   'Львів'),
('Приватні особи (викуп авто)', 'приватна особа',    NULL,            NULL,                            'Київ'),
('Tesla Europe Import',       'виробник',           NULL,            NULL,                            'Берлін');

-- 4.7 Комплектації
INSERT INTO trims (model_id, trim_name, fuel_type, engine_volume, power_hp, transmission_type,
                   drive_type, doors_count, seats_count, battery_capacity_kwh, base_price, specs, description) VALUES
(1,  'Comfort 2.5',        'бензин', 2.5, 200, 'автоматична',  'передній', 4, 5, NULL, 31000,
     '{"consumption_l_100km":7.6,"trunk_l":493,"fuel_tank_l":60,"length_mm":4885}', 'Базова комплектація Camry з атмосферним двигуном 2.5'),
(1,  'Hybrid Premium',     'гібрид', 2.5, 222, 'варіатор',     'передній', 4, 5, 1.6,  38500,
     '{"consumption_l_100km":4.6,"trunk_l":424,"fuel_tank_l":50,"length_mm":4885}', 'Гібридна версія з багатим оснащенням'),
(2,  'Style 2.0',          'бензин', 2.0, 173, 'варіатор',     'повний',   5, 5, NULL, 33500,
     '{"consumption_l_100km":7.8,"trunk_l":580,"fuel_tank_l":55,"length_mm":4600}', 'RAV4 з повним приводом та атмосферним двигуном'),
(2,  'Hybrid Luxury',      'гібрид', 2.5, 222, 'варіатор',     'повний',   5, 5, 1.6,  42500,
     '{"consumption_l_100km":5.8,"trunk_l":580,"fuel_tank_l":55,"length_mm":4600}', 'Топова гібридна комплектація RAV4'),
(3,  'xDrive30d',          'дизель', 3.0, 286, 'автоматична',  'повний',   5, 5, NULL, 76000,
     '{"consumption_l_100km":7.3,"trunk_l":650,"fuel_tank_l":80,"length_mm":4922}', 'Преміальний дизельний X5 з 8-ступінчастим автоматом'),
(4,  '320i',               'бензин', 2.0, 184, 'автоматична',  'задній',   4, 5, NULL, 44000,
     '{"consumption_l_100km":6.4,"trunk_l":480,"fuel_tank_l":59,"length_mm":4709}', 'Спортивний седан із заднім приводом'),
(5,  'Comfort 1.6 T-GDi',  'бензин', 1.6, 150, 'автоматична',  'передній', 5, 5, NULL, 28500,
     '{"consumption_l_100km":7.9,"trunk_l":620,"fuel_tank_l":54,"length_mm":4500}', 'Tucson з турбомотором 1.6'),
(6,  'Style 1.6 MT',       'бензин', 1.6, 123, 'механічна',    'передній', 4, 5, NULL, 21500,
     '{"consumption_l_100km":6.9,"trunk_l":474,"fuel_tank_l":47,"length_mm":4675}', 'Доступний седан з механічною коробкою'),
(7,  'Ambition 2.0 TDI',   'дизель', 2.0, 150, 'механічна',    'передній', 5, 5, NULL, 28000,
     '{"consumption_l_100km":4.9,"trunk_l":640,"fuel_tank_l":50,"length_mm":4689}', 'Економічний дизельний універсал'),
(7,  'Style 1.5 TSI',      'бензин', 1.5, 150, 'роботизована', 'передній', 5, 5, NULL, 30500,
     '{"consumption_l_100km":6.1,"trunk_l":640,"fuel_tank_l":50,"length_mm":4689}', 'Octavia з бензиновим турбомотором та DSG'),
(8,  'Long Range AWD',     'електро', NULL, 450, 'автоматична', 'повний',  4, 5, 78.1, 45000,
     '{"range_km_wltp":629,"trunk_l":594,"dc_charge_kw":250,"length_mm":4720}', 'Електромобіль із запасом ходу понад 600 км'),
(9,  'Life 1.5 TSI',       'бензин', 1.5, 130, 'механічна',    'передній', 5, 5, NULL, 25500,
     '{"consumption_l_100km":6.0,"trunk_l":380,"fuel_tank_l":50,"length_mm":4284}', 'Класичний хетчбек Golf'),
(10, 'Elegance 2.0 TDI',   'дизель', 2.0, 150, 'роботизована', 'повний',   5, 5, NULL, 36000,
     '{"consumption_l_100km":6.2,"trunk_l":615,"fuel_tank_l":58,"length_mm":4509}', 'Tiguan із повним приводом 4Motion'),
(6,  'Style 1.6 LPG',      'газ',    1.6, 123, 'механічна',    'передній', 4, 5, NULL, 22500,
     '{"consumption_l_100km":9.2,"trunk_l":474,"fuel_tank_l":47,"gas_tank_l":40,"length_mm":4675}', 'Elantra із заводським газобалонним обладнанням');

-- 4.8 Склад комплектацій: стандартне обладнання
INSERT INTO trim_options (trim_id, option_id, availability, extra_price)
SELECT t, o, 'стандарт', 0 FROM (VALUES
 (1,1),(1,2),(1,3),(1,4),(1,5),(1,14),(1,16),(1,26),(1,19),(1,25),
 (2,1),(2,2),(2,3),(2,4),(2,6),(2,7),(2,8),(2,11),(2,15),(2,16),(2,17),(2,18),(2,20),(2,23),(2,26),(2,27),(2,28),(2,29),(2,30),
 (3,1),(3,2),(3,3),(3,4),(3,6),(3,14),(3,16),(3,19),(3,26),(3,25),(3,27),
 (4,1),(4,2),(4,3),(4,4),(4,6),(4,7),(4,8),(4,11),(4,13),(4,15),(4,16),(4,17),(4,20),(4,23),(4,26),(4,27),(4,28),(4,29),(4,30),
 (5,1),(5,2),(5,3),(5,4),(5,6),(5,7),(5,8),(5,9),(5,11),(5,15),(5,16),(5,20),(5,23),(5,26),(5,27),(5,28),(5,29),(5,30),
 (6,1),(6,2),(6,3),(6,4),(6,6),(6,14),(6,16),(6,19),(6,23),(6,26),(6,27),
 (7,1),(7,2),(7,3),(7,4),(7,5),(7,14),(7,16),(7,19),(7,26),
 (8,1),(8,2),(8,3),(8,5),(8,14),(8,16),
 (9,1),(9,2),(9,3),(9,4),(9,6),(9,14),(9,16),(9,19),(9,26),
 (10,1),(10,2),(10,3),(10,4),(10,6),(10,14),(10,16),(10,19),(10,23),(10,26),(10,27),
 (11,1),(11,2),(11,3),(11,4),(11,6),(11,7),(11,8),(11,10),(11,11),(11,15),(11,16),(11,17),(11,18),(11,20),(11,23),(11,26),(11,27),(11,28),(11,29),(11,30),
 (12,1),(12,2),(12,3),(12,4),(12,5),(12,14),(12,16),(12,19),(12,26),
 (13,1),(13,2),(13,3),(13,4),(13,6),(13,7),(13,15),(13,16),(13,19),(13,23),(13,26),(13,27),(13,28),
 (14,1),(14,2),(14,3),(14,5),(14,14),(14,16)
) v(t, o);

-- Опції за доплату
INSERT INTO trim_options (trim_id, option_id, availability, extra_price)
SELECT t, o, 'опція', p FROM (VALUES
 (1,6,400),(1,7,300),(1,8,1500),(1,10,1200),(1,20,900),(1,23,700),(1,27,450),(1,28,1000),(1,18,200),
 (2,10,1500),(2,13,600),(2,9,700),(2,24,900),
 (3,7,350),(3,8,1800),(3,10,1400),(3,22,500),(3,23,800),(3,28,1100),(3,11,400),
 (4,10,1500),(4,22,500),(4,24,1000),(4,18,200),
 (5,10,2200),(5,17,2800),(5,24,1800),(5,13,900),(5,31,5500),(5,22,1100),
 (6,8,1900),(6,7,450),(6,10,1600),(6,17,1200),(6,28,1300),(6,31,4200),(6,18,300),
 (7,6,400),(7,7,350),(7,8,1400),(7,10,1100),(7,23,600),(7,27,450),(7,28,900),(7,20,700),
 (8,6,300),(8,7,250),(8,26,300),(8,27,350),(8,23,500),(8,19,500),(8,21,150),
 (9,7,300),(9,8,1500),(9,10,1200),(9,23,700),(9,27,400),(9,28,950),(9,22,550),(9,18,200),(9,13,500),
 (10,7,300),(10,8,1500),(10,10,1200),(10,28,950),(10,22,550),(10,17,900),(10,18,200),
 (11,22,1000),
 (12,6,450),(12,7,300),(12,27,400),(12,28,900),(12,23,650),(12,10,1100),(12,18,200),
 (13,8,1800),(13,10,1500),(13,20,800),(13,17,1000),(13,13,700),(13,22,650),(13,24,900),
 (14,6,300),(14,7,250),(14,26,300),(14,27,350),(14,23,500),(14,19,500),(14,21,150)
) v(t, o, p);

-- 4.9 Менеджери
INSERT INTO managers (last_name, first_name, middle_name, job_title, supervisor_id, phone, email,
                      hire_date, fire_date, salary, commission_rate) VALUES
('Шевченко', 'Дмитро',  'Васильович', 'керівник відділу',   NULL, '+380441234501', 'shevchenko.d@autosalon.example.com', '2019-03-15', NULL,         45000, 1.50),
('Ткаченко', 'Наталія', 'Сергіївна',  'старший менеджер',   1,    '+380441234502', 'tkachenko.n@autosalon.example.com',  '2021-06-01', NULL,         32000, 1.20),
('Кравець',  'Віталій', 'Олегович',   'менеджер з продажу', 2,    '+380441234503', 'kravets.v@autosalon.example.com',    '2023-01-10', NULL,         24000, 1.00),
('Лисенко',  'Андрій',  'Павлович',   'менеджер з продажу', 2,    '+380441234504', 'lysenko.a@autosalon.example.com',    '2025-09-01', NULL,         22000, 1.00),
('Мазур',    'Олена',   'Іванівна',   'менеджер з продажу', 2,    '+380441234505', 'mazur.o@autosalon.example.com',      '2022-02-01', '2026-03-31', 23000, 1.00);

-- 4.10 Клієнти
INSERT INTO clients (last_name, first_name, middle_name, birth_date, phone, email, passport_number,
                     tax_id, driver_license, city, address, registration_date, marketing_consent, notes) VALUES
('Іваненко',   'Олег',    'Петрович',     '1985-03-12', '+380501112233', 'ivanenko.o@example.com',   'AA123456',  '3012345678', 'AAA100001', 'Київ',    'вул. Хрещатик, 10',        '2026-01-15', TRUE,  NULL),
('Коваленко',  'Марія',   'Іванівна',     '1990-07-25', '+380671234567', 'kovalenko.m@example.com',  'AA123457',  '3123456789', 'AAA100002', 'Київ',    'вул. Саксаганського, 22',  '2026-02-03', TRUE,  NULL),
('Петренко',   'Андрій',  'Сергійович',   '1978-11-02', '+380931112244', 'petrenko.a@example.com',   'AA123458',  '2876543210', 'AAA100003', 'Львів',   'вул. Городоцька, 5',       '2026-02-28', FALSE, 'Постійний клієнт'),
('Сидоренко',  'Ольга',   'Вікторівна',   '1992-05-18', '+380631234599', 'sydorenko.o@example.com',  'AA123459',  '3234567890', 'AAA100004', 'Одеса',   'вул. Дерибасівська, 7',    '2026-03-20', TRUE,  NULL),
('Бондаренко', 'Ігор',    'Миколайович',  '1981-01-30', '+380501239988', 'bondarenko.i@example.com', 'AA123460',  '3098765432', 'AAA100005', 'Київ',    'просп. Перемоги, 44',      '2026-04-10', TRUE,  NULL),
('Мельник',    'Тетяна',  'Олександрівна','1995-09-09', '+380971237766', 'melnyk.t@example.com',    'AA123461',  '3345678901', 'AAA100006', 'Дніпро',  'вул. Робоча, 12',          '2026-05-22', FALSE, NULL),
('Шевчук',     'Віктор',  'Павлович',     '1974-12-14', '+380681112200', 'shevchuk.v@example.com',   '123456789', '2765432109', 'AAA100007', 'Харків',  'вул. Сумська, 31',         '2026-06-05', TRUE,  'Паспорт у вигляді ID-картки'),
('Бойко',      'Наталія', 'Андріївна',    '1988-04-04', '+380731234500', 'boyko.n@example.com',      'AA123462',  '3123409876', 'AAA100008', 'Київ',    'вул. Лесі Українки, 9',    '2026-07-12', TRUE,  NULL),
('Ткачук',     'Денис',   'Романович',    '2001-02-20', '+380501110011', 'tkachuk.d@example.com',    NULL,        NULL,         NULL,        'Вінниця', NULL,                       '2026-10-20', TRUE,  'Потенційний клієнт, документів ще немає'),
('Олійник',    'Сергій',  'Миколайович',  '1969-08-08', '+380991112233', 'oliynyk.s@example.com',    'AA123463',  '2543210987', 'AAA100010', 'Полтава', 'вул. Соборності, 3',       '2026-08-30', FALSE, NULL);

-- 4.11 Автомобілі (усі додаються як «в наявності»; статуси змінюють тригери)
INSERT INTO cars (trim_id, supplier_id, color_id, vin_code, registration_number, manufacture_year,
                  car_condition, mileage, owners_count, had_accident, interior, acquisition_type,
                  arrival_date, purchase_price, price, title, description) VALUES
-- 1
(1, 1, 1, 'JTNB11HK5P3000101', NULL, 2026, 'новий', 12, 0, FALSE, 'тканина', 'закупівля', '2026-08-20', 28500, 33500,
 'Toyota Camry 2.5 Comfort, білий',
 'Новий автомобіль з офіційної поставки. Надійний седан бізнес-класу, економічний атмосферний двигун 2.5, автоматична коробка передач. Гарантія виробника 3 роки.'),
-- 2
(2, 1, 2, 'JTNB21HK2P3000102', NULL, 2026, 'новий', 25, 0, FALSE, 'шкіра', 'закупівля', '2026-09-02', 35200, 41500,
 'Toyota Camry Hybrid Premium, чорний металік',
 'Гібридний седан у максимальній комплектації: шкіряний салон, JBL-аудіосистема, адаптивний круїз-контроль, витрата палива близько 4.6 л на 100 км.'),
-- 3
(3, 1, 3, 'JTMW13FV8N3000103', NULL, 2025, 'новий', 20, 0, FALSE, 'тканина', 'закупівля', '2026-03-05', 30500, 35000,
 'Toyota RAV4 2.0 Style 4x4, сірий металік',
 'Кросовер з повним приводом та варіатором. Просторий салон, багажник 580 л, камера заднього огляду, парктроніки.'),
-- 4
(4, 1, 4, 'JTMRB3FV4N3000104', NULL, 2026, 'новий', 15, 0, FALSE, 'шкіра', 'закупівля', '2026-04-02', 39000, 44500,
 'Toyota RAV4 Hybrid Luxury, сріблястий',
 'Топова гібридна комплектація: шкіряний салон, електропривід багажника, панорамний люк, повний пакет систем безпеки Toyota Safety Sense.'),
-- 5
(5, 2, 2, 'WBACV61090L000105', NULL, 2026, 'новий', 30, 0, FALSE, 'шкіра', 'закупівля', '2026-09-10', 69000, 79500,
 'BMW X5 xDrive30d M Sport, чорний',
 'Преміальний позашляховик з дизельним двигуном 3.0 (286 к.с.). Пакет M Sport, адаптивне освітлення, аудіосистема Premium, панорамний дах.'),
-- 6 (вживаний)
(6, 4, 1, 'WBA8E1C50L7000106', 'KA1234AB', 2022, 'вживаний', 38000, 1, FALSE, 'шкіра', 'закупівля', '2026-09-25', 29500, 33900,
 'BMW 320i 2022, білий, один власник',
 'Автомобіль з офіційного сервісу, повна сервісна історія, один власник, без ДТП. Шкіряний салон, адаптивний круїз-контроль, пробіг 38 тис. км.'),
-- 7
(7, 3, 6, 'KMHJ3813AP7000107', NULL, 2026, 'новий', 10, 0, FALSE, 'тканина', 'закупівля', '2026-09-15', 25000, 29500,
 'Hyundai Tucson 1.6 T-GDi Comfort, червоний перламутр',
 'Сучасний кросовер із турбомотором 1.6 та автоматичною коробкою. Гарантія виробника 5 років.'),
-- 8
(8, 3, 1, 'KMHD84LF5NU000108', NULL, 2025, 'новий', 8, 0, FALSE, 'тканина', 'закупівля', '2026-04-20', 19000, 22500,
 'Hyundai Elantra 1.6 Style MT, білий',
 'Доступний седан з механічною коробкою передач. Економічний, надійний, з гарантією 5 років без обмеження пробігу.'),
-- 9 (вживаний)
(9, 4, 7, 'TMBJJ7NE6M0000109', 'AA5678CC', 2021, 'вживаний', 62000, 2, FALSE, 'тканина', 'закупівля', '2025-12-10', 18500, 22900,
 'Skoda Octavia 2.0 TDI 2021, зелений',
 'Економічний дизельний універсал, пробіг 62 тис. км, два власники, сервісна книжка. Ідеальний для сім’ї та поїздок.'),
-- 10
(10, 4, 3, 'TMBJJ7NE2P0000110', NULL, 2026, 'новий', 5, 0, FALSE, 'екошкіра', 'закупівля', '2026-09-18', 27000, 31500,
 'Skoda Octavia 1.5 TSI Style DSG, сірий',
 'Універсал з турбомотором 1.5 TSI та роботизованою коробкою DSG. Великий багажник 640 л, адаптивний круїз.'),
-- 11
(11, 6, 2, '5YJ3E1EA7PF000111', NULL, 2026, 'новий', 15, 0, FALSE, 'екошкіра', 'закупівля', '2026-07-05', 41000, 47500,
 'Tesla Model 3 Long Range AWD, чорний',
 'Електромобіль із запасом ходу до 629 км (WLTP), швидка зарядка до 250 кВт, автопілот. Гарантія 4 роки на авто та 8 років на батарею.'),
-- 12 (вживаний)
(12, 4, 5, 'WVWZZZAUZPW000112', 'KB3344BC', 2023, 'вживаний', 21000, 1, FALSE, 'тканина', 'закупівля', '2026-02-25', 20800, 24500,
 'Volkswagen Golf 1.5 TSI Life 2023, синій',
 'Хетчбек з пробігом 21 тис. км, один власник, офіційне обслуговування. Механічна коробка, економічний двигун.'),
-- 13
(13, 4, 8, 'WVGZZZ5NZPW000113', NULL, 2026, 'новий', 12, 0, FALSE, 'шкіра', 'закупівля', '2026-09-05', 33500, 39500,
 'Volkswagen Tiguan 2.0 TDI Elegance 4Motion, сірий матовий',
 'Дизельний кросовер з повним приводом 4Motion. Матове покриття кузова, шкіряний салон, адаптивний круїз-контроль.'),
-- 14 (вживаний, газ)
(14, 3, 2, 'KMHD84LF9NU000114', 'KC7788CE', 2022, 'вживаний', 54000, 1, FALSE, 'тканина', 'закупівля', '2026-08-01', 14800, 17900,
 'Hyundai Elantra 1.6 LPG 2022, чорний',
 'Економічний седан із заводським газобалонним обладнанням. Пробіг 54 тис. км, один власник.'),
-- 15 (trade-in)
(8, NULL, 5, 'KMHD84LF2KU000115', 'KE9012EH', 2019, 'вживаний', 98000, 2, FALSE, 'тканина', 'trade-in', '2026-06-12', 10500, 12900,
 'Hyundai Elantra 1.6 2019, синій (trade-in)',
 'Авто прийняте в залік від клієнта. Два власники, пробіг 98 тис. км, повна передпродажна діагностика пройдена.'),
-- 16 (trade-in)
(12, NULL, 4, 'WVWZZZAUZHW000116', 'KH4455HK', 2017, 'вживаний', 135000, 3, FALSE, 'тканина', 'trade-in', '2026-04-22', 9000, 10900,
 'Volkswagen Golf 2017, сріблястий (trade-in)',
 'Три власники, пробіг 135 тис. км. Автомобіль у хорошому технічному стані, потребує косметичного ремонту бампера.'),
-- 17 (викуп)
(1, 5, 3, 'JTNB11HK0L3000117', 'KA8899PP', 2020, 'вживаний', 71000, 1, FALSE, 'тканина', 'викуп', '2026-09-20', 19500, 24500,
 'Toyota Camry 2.5 2020, сірий, один власник',
 'Придбаний у першого власника. Пробіг 71 тис. км, обслуговувався в офіційного дилера, без ДТП.'),
-- 18 (вживаний, було ДТП)
(3, 4, 4, 'JTMW13FV3N3000118', 'KI2020IK', 2022, 'вживаний', 41000, 1, TRUE, 'тканина', 'закупівля', '2026-10-05', 24800, 27900,
 'Toyota RAV4 2.0 2022, сріблястий (було ДТП)',
 'Легке ДТП у минулому (заміна переднього бампера, усі роботи задокументовані). Ціна знижена. Пробіг 41 тис. км.');

-- 4.12 Опції, встановлені на конкретних авто
INSERT INTO car_options (car_id, option_id, installed_price) VALUES
(1, 6, 400), (1, 7, 300),
(2, 10, 1500), (2, 24, 900),
(3, 7, 350), (3, 22, 500),
(4, 10, 1500), (4, 22, 500),
(5, 10, 2200), (5, 17, 2800), (5, 24, 1800), (5, 31, 5500),
(6, 8, 1900), (6, 28, 1300),
(10, 8, 1500), (10, 28, 950), (10, 17, 900),
(11, 22, 1000),
(12, 27, 400),
(13, 8, 1800), (13, 10, 1500);

-- 4.13 Фото
INSERT INTO car_photos (car_id, photo_url, caption, is_main, sort_order) VALUES
(1,  '/media/cars/1/front.jpg',    'Вигляд спереду',    TRUE,  0),
(1,  '/media/cars/1/interior.jpg', 'Салон',             FALSE, 1),
(2,  '/media/cars/2/front.jpg',    'Вигляд спереду',    TRUE,  0),
(2,  '/media/cars/2/interior.jpg', 'Салон',             FALSE, 1),
(3,  '/media/cars/3/front.jpg',    'Вигляд спереду',    TRUE,  0),
(4,  '/media/cars/4/front.jpg',    'Вигляд спереду',    TRUE,  0),
(5,  '/media/cars/5/front.jpg',    'Вигляд спереду',    TRUE,  0),
(5,  '/media/cars/5/side.jpg',     'Вигляд збоку',      FALSE, 1),
(5,  '/media/cars/5/interior.jpg', 'Салон',             FALSE, 2),
(6,  '/media/cars/6/front.jpg',    'Вигляд спереду',    TRUE,  0),
(9,  '/media/cars/9/front.jpg',    'Вигляд спереду',    TRUE,  0),
(11, '/media/cars/11/front.jpg',   'Вигляд спереду',    TRUE,  0),
(11, '/media/cars/11/screen.jpg',  'Центральний екран', FALSE, 1),
(13, '/media/cars/13/front.jpg',   'Вигляд спереду',    TRUE,  0),
(17, '/media/cars/17/front.jpg',   'Вигляд спереду',    TRUE,  0);

-- 4.14 Зміни цін (тригер запише їх в car_price_history)
UPDATE cars SET price = 32500 WHERE car_id = 1;
UPDATE cars SET price = 40500 WHERE car_id = 2;
UPDATE cars SET price = 78500 WHERE car_id = 5;
UPDATE cars SET price = 38500 WHERE car_id = 13;
UPDATE cars SET price = 23800 WHERE car_id = 17;
UPDATE cars SET price = 37500 WHERE car_id = 3;      -- піднято
UPDATE cars SET price = 35000 WHERE car_id = 3;      -- повернуто

-- 4.15 Додаткові послуги
INSERT INTO additional_services (service_name, category, price, description) VALUES
('Страхування КАСКО (1 рік)',                'страхування',           1100, 'Повне страхування авто на 12 місяців'),
('Страхування ОСЦПВ (1 рік)',                'страхування',            200, 'Обов’язкове страхування цивільної відповідальності'),
('Комплект гумових килимків',                'обладнання',              80, 'Килимки в салон і багажник'),
('Реєстрація авто в сервісному центрі МВС',  'оформлення документів',  150, 'Постановка на облік, отримання номерних знаків'),
('Зимовий комплект шин',                     'обладнання',             600, 'Чотири зимові шини з шиномонтажем'),
('Домашня зарядна станція (Wallbox)',        'обладнання',             900, 'Станція 11 кВт з монтажем'),
('Антикорозійна обробка кузова',             'обслуговування',         250, 'Обробка днища та прихованих порожнин'),
('Тонування задніх стекол',                  'обладнання',             200, 'Плівка з гарантією 2 роки');

-- 4.16 Тест-драйви
INSERT INTO test_drives (car_id, client_id, manager_id, start_time, end_time, status, feedback) VALUES
(3,  4,  3, '2026-04-10 11:00', '2026-04-10 11:45', 'проведено',         'Сподобався просторий салон, клієнт готовий до покупки'),
(4,  5,  2, '2026-05-05 14:00', '2026-05-05 14:40', 'проведено',         'Цікавить лізинг, враження позитивні'),
(11, 8,  2, '2026-07-25 10:00', '2026-07-25 10:30', 'проведено',         'Захоплена динамікою та автопілотом'),
(13, 8,  3, '2026-09-28 12:00', '2026-09-28 12:45', 'клієнт не прийшов', NULL),
(5,  3,  2, '2026-10-20 12:00', '2026-10-20 13:00', 'проведено',         'Дуже задоволений, просить забронювати'),
(10, 2,  3, '2026-10-23 15:00', '2026-10-23 15:45', 'проведено',         'Порівнює з Tiguan'),
(7,  10, 4, '2026-10-27 16:00', '2026-10-27 16:30', 'заплановано',       NULL),
(2,  6,  4, '2026-10-28 11:00', '2026-10-28 12:00', 'заплановано',       NULL);

-- 4.17 Бронювання
INSERT INTO reservations (car_id, client_id, manager_id, reserved_at, expires_at, deposit_amount) VALUES
(3,  4, 3, '2026-04-15 12:00', '2026-04-25 18:00',  500),   -- 1: стане «оформлено» після продажу
(1,  2, 3, '2026-09-01 10:30', '2026-09-08 18:00',  300),   -- 2: далі прострочене
(13, 8, 3, '2026-10-01 11:00', '2026-10-08 18:00',  500),   -- 3: далі скасоване
(5,  3, 2, '2026-10-22 13:00', '2026-10-29 18:00', 2000),   -- 4: активне
(10, 2, 3, '2026-10-24 12:00', '2026-10-31 18:00', 1000);   -- 5: активне

UPDATE reservations SET status = 'прострочене' WHERE reservation_id = 2;
UPDATE reservations SET status = 'скасоване'   WHERE reservation_id = 3;

-- 4.18 Продажі (contract_number формується тригером)
INSERT INTO sales (car_id, client_id, manager_id, sale_date, list_price, discount_amount, payment_type) VALUES
(9,  1,  5, '2026-02-20', 22900,  400, 'готівка'),        -- 1
(12, 3,  2, '2026-03-18', 24500,    0, 'безготівковий'),  -- 2
(3,  4,  3, '2026-04-22', 35000,  500, 'кредит'),         -- 3 (є бронь, trade-in)
(4,  5,  2, '2026-05-14', 44500, 1000, 'лізинг'),         -- 4
(8,  6,  4, '2026-06-12', 22500,  500, 'безготівковий'),  -- 5 (trade-in)
(11, 8,  2, '2026-07-30', 47500, 1500, 'безготівковий'),  -- 6
(14, 7,  3, '2026-09-10', 17900,  400, 'готівка'),         -- 7
(6, 10,  4, '2026-10-15', 33900,  900, 'кредит');         -- 8

-- 4.19 Додаткові послуги в договорах (спочатку послуги — потім платежі)
INSERT INTO sale_services (sale_id, service_id, quantity, unit_price) VALUES
(1, 2, 1,  200),
(2, 8, 1,  200),
(3, 1, 1, 1100), (3, 3, 1, 80),
(4, 4, 1,  150),
(5, 5, 1,  600),
(6, 6, 1,  900),
(7, 3, 1,   80),
(8, 1, 1, 1100);

-- 4.20 Trade-in
INSERT INTO trade_ins (sale_id, car_id, appraised_value, appraisal_date, appraised_by, notes) VALUES
(3, 16,  9000, '2026-04-22', 3, 'Оцінка за Eurotax з урахуванням пробігу 135 тис. км'),
(5, 15, 10500, '2026-06-12', 4, 'Оцінка за ринковими цінами, стан добрий');

-- 4.21 Платежі
INSERT INTO payments (sale_id, payment_date, amount, payment_method, document_number, notes) VALUES
-- договір 1: 22500 + 200 = 22700
(1, '2026-02-20', 22700, 'готівка', 'KV-0001', NULL),
-- договір 2: 24500 + 200 = 24700
(2, '2026-03-18', 24500, 'безготівковий переказ', 'PP-0112', NULL),
(2, '2026-03-18',   200, 'банківська картка',     'KV-0002', 'Тонування'),
-- договір 3: 34500 + 1180 = 35680
(3, '2026-04-22',   500, 'залік завдатку',        'ZD-0001', 'Завдаток від 15.04.2026'),
(3, '2026-04-22',  1000, 'готівка',               'KV-0003', 'Власний внесок'),
(3, '2026-04-22',  9000, 'залік trade-in',        'TI-0001', 'Golf 2017'),
(3, '2026-04-24', 24000, 'кредитні кошти',        'BK-5521', 'Перерахування від банку'),
(3, '2026-04-22',  1180, 'банківська картка',     'KV-0004', 'КАСКО + килимки'),
-- договір 4: 43500 + 150 = 43650
(4, '2026-05-14',  9500, 'банківська картка',     'KV-0005', 'Авансовий лізинговий внесок'),
(4, '2026-05-18', 34000, 'кредитні кошти',        'LZ-3301', 'Від лізингової компанії'),
(4, '2026-05-14',   150, 'банківська картка',     'KV-0006', NULL),
-- договір 5: 22000 + 600 = 22600
(5, '2026-06-12', 10500, 'залік trade-in',        'TI-0002', 'Elantra 2019'),
(5, '2026-06-12', 11500, 'банківська картка',     'KV-0007', NULL),
(5, '2026-06-12',   600, 'банківська картка',     'KV-0008', 'Зимові шини'),
-- договір 6: 46000 + 900 = 46900
(6, '2026-07-30', 30000, 'безготівковий переказ', 'PP-0201', 'Перший платіж'),
(6, '2026-08-05', 16000, 'безготівковий переказ', 'PP-0215', 'Остаточний розрахунок'),
(6, '2026-07-30',   900, 'банківська картка',     'KV-0009', 'Wallbox'),
-- договір 7: 17500 + 80 = 17580
(7, '2026-09-10', 17580, 'готівка',               'KV-0010', NULL),
-- договір 8: 33000 + 1100 = 34100 — оплачено лише власний внесок
(8, '2026-10-15', 13000, 'банківська картка',     'KV-0011', 'Власний внесок');

-- 4.22 Кредит / лізинг
INSERT INTO financing_agreements (sale_id, financing_type, financier_name, financed_amount, down_payment,
                                  term_months, interest_rate, monthly_payment, agreement_date, status) VALUES
(3, 'кредит', 'Банк «Дніпро-Кредит»',                24000, 10500, 60, 12.50,  540.10, '2026-04-22', 'діючий'),
(4, 'лізинг', 'Лізингова компанія «Авто-Лізинг»',    34000,  9500, 48,  9.90,  861.00, '2026-05-14', 'діючий'),
(8, 'кредит', 'Банк «Дніпро-Кредит»',                20000, 13000, 36, 13.50,  678.80, '2026-10-15', 'схвалено');

-- 4.23 Гарантії
INSERT INTO warranties (sale_id, warranty_type, start_date, end_date, mileage_limit, terms) VALUES
(1, 'дилерська', '2026-02-20', '2026-08-20',  10000, 'Дилерська гарантія на двигун та КПП, 6 місяців'),
(2, 'дилерська', '2026-03-18', '2026-09-18',  10000, 'Дилерська гарантія на двигун та КПП, 6 місяців'),
(3, 'заводська', '2026-04-22', '2029-04-22', 100000, 'Заводська гарантія Toyota, 3 роки'),
(3, 'розширена', '2029-04-22', '2031-04-22', 150000, 'Розширена гарантія +2 роки'),
(4, 'заводська', '2026-05-14', '2031-05-14', 150000, 'Заводська гарантія Toyota Hybrid, 5 років'),
(5, 'заводська', '2026-06-12', '2031-06-12', NULL,   'Заводська гарантія Hyundai, 5 років без обмеження пробігу'),
(6, 'заводська', '2026-07-30', '2030-07-30',  80000, 'Заводська гарантія Tesla, 4 роки'),
(6, 'розширена', '2026-07-30', '2034-07-30', 160000, 'Гарантія на тягову батарею, 8 років'),
(7, 'дилерська', '2026-09-10', '2026-12-10',   5000, 'Дилерська гарантія, 3 місяці'),
(8, 'дилерська', '2026-10-15', '2027-04-15',  10000, 'Дилерська гарантія, 6 місяців');

-- 4.24 Завершення життєвого циклу договорів (лише за повної оплати)
UPDATE sales SET status = 'видано', delivery_date = '2026-02-22' WHERE sale_id = 1;
UPDATE sales SET status = 'видано', delivery_date = '2026-03-20' WHERE sale_id = 2;
UPDATE sales SET status = 'видано', delivery_date = '2026-04-25' WHERE sale_id = 3;
UPDATE sales SET status = 'видано', delivery_date = '2026-05-20' WHERE sale_id = 4;
UPDATE sales SET status = 'видано', delivery_date = '2026-06-14' WHERE sale_id = 5;
UPDATE sales SET status = 'видано', delivery_date = '2026-08-06' WHERE sale_id = 6;
UPDATE sales SET status = 'оплачено'                              WHERE sale_id = 7;
-- договір 8 залишається «оформлено»: очікується надходження кредитних коштів

-- =====================================================================
-- 5. ПРЕДСТАВЛЕННЯ (VIEW)
-- =====================================================================

-- 5.1 Каталог автомобілів з характеристиками
CREATE VIEW v_car_catalog AS
SELECT c.car_id,
       b.brand_name,
       m.model_name,
       t.trim_name,
       c.manufacture_year,
       c.car_condition,
       t.fuel_type,
       t.engine_volume,
       t.power_hp,
       t.transmission_type,
       t.drive_type,
       c.mileage,
       col.color_name,
       c.price,
       c.status,
       c.title
FROM cars c
JOIN trims t       ON t.trim_id = c.trim_id
JOIN car_models m  ON m.model_id = t.model_id
JOIN brands b      ON b.brand_id = m.brand_id
JOIN colors col    ON col.color_id = c.color_id;

-- 5.2 Повна комплектація авто: стандартне обладнання + встановлені опції
CREATE VIEW v_car_equipment AS
SELECT c.car_id, oc.category_name, o.option_name,
       'стандарт'::TEXT AS source, 0::NUMERIC(10,2) AS price
FROM cars c
JOIN trim_options tro ON tro.trim_id = c.trim_id AND tro.availability = 'стандарт'
JOIN options o ON o.option_id = tro.option_id
JOIN option_categories oc ON oc.category_id = o.category_id
UNION ALL
SELECT co.car_id, oc.category_name, o.option_name,
       'встановлено'::TEXT, co.installed_price
FROM car_options co
JOIN options o ON o.option_id = co.option_id
JOIN option_categories oc ON oc.category_id = o.category_id;

-- 5.3 Звіт по продажах (з маржою)
CREATE VIEW v_sales_report AS
SELECT s.sale_id,
       s.contract_number,
       s.sale_date,
       b.brand_name,
       m.model_name,
       t.trim_name,
       c.vin_code,
       cl.last_name || ' ' || cl.first_name AS client,
       mg.last_name || ' ' || mg.first_name AS manager,
       s.list_price,
       s.discount_amount,
       s.sale_price,
       s.payment_type,
       s.status,
       c.purchase_price,
       s.sale_price - c.purchase_price AS margin
FROM sales s
JOIN cars c        ON c.car_id = s.car_id
JOIN trims t       ON t.trim_id = c.trim_id
JOIN car_models m  ON m.model_id = t.model_id
JOIN brands b      ON b.brand_id = m.brand_id
JOIN clients cl    ON cl.client_id = s.client_id
JOIN managers mg   ON mg.manager_id = s.manager_id;

-- 5.4 Баланс розрахунків за договорами
CREATE VIEW v_sale_balance AS
SELECT s.sale_id,
       s.contract_number,
       cl.last_name || ' ' || cl.first_name AS client,
       s.sale_price,
       fn_sale_services_total(s.sale_id)                      AS services_total,
       fn_sale_total_due(s.sale_id)                           AS total_due,
       fn_sale_paid(s.sale_id)                                AS paid,
       fn_sale_total_due(s.sale_id) - fn_sale_paid(s.sale_id) AS balance,
       s.status
FROM sales s
JOIN clients cl ON cl.client_id = s.client_id;

-- 5.5 Ефективність менеджерів
CREATE VIEW v_manager_performance AS
SELECT m.manager_id,
       m.last_name || ' ' || m.first_name AS manager,
       m.job_title,
       COUNT(s.sale_id)                   AS sales_count,
       COALESCE(SUM(s.sale_price), 0)     AS revenue,
       m.commission_rate,
       ROUND(COALESCE(SUM(s.sale_price), 0) * m.commission_rate / 100, 2) AS commission
FROM managers m
LEFT JOIN sales s ON s.manager_id = m.manager_id
GROUP BY m.manager_id;






