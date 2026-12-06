# Disney Movie Collector

Ruby-застосунок для збирання даних про мультфільми з [Wikipedia](https://en.wikipedia.org/wiki/List_of_Walt_Disney_Animation_Studios_films), збереження в SQLite або MongoDB та експорту в JSON, CSV і YAML.

Підтримує YAML-конфігурацію, власну DSL, завантаження зображень із кешуванням, багатопотоковість, асинхронний запуск, ZIP-архівування та фонову поштову доставку.

## Встановлення

Потрібні Ruby 3.4 із Bundler. Для MongoDB і поштової демонстрації — запущений Docker Desktop із Docker Compose.

Усі команди виконуйте з папки проєкту.

```powershell
bundle install
```

## Конфігурація

| Файл | Режим |
|---|---|
| `config/settings.yml` | SQLite, зображення та ZIP; пошта вимкнена |
| `additional/config/settings_mongodb.yml` | MongoDB |
| `additional/config/settings_mailpit.yml` | Поштова доставка через Mailpit |

Основні секції YAML: `source` — адреса, поля й CSS-селектори; `database` — сховище; `output` — формати й каталог експорту; `images` — зображення та кількість потоків; `archive` — ZIP; `delivery` — SMTP; `application` і `logging` — назва та журналювання.

Налаштування перевіряються перед запуском. Для SMTP з автентифікацією логін і пароль задаються через змінні середовища, названі в `username_env` та `password_env`.

## Запуск

Основний режим із SQLite:

```powershell
bundle exec ruby main.rb
```

DSL — опис у `additional/pipelines/disney_movies.rb`:

```powershell
bundle exec ruby additional/dsl_main.rb
```

Асинхронний режим — окремий потік із відображенням стану й очікуванням завершення:

```powershell
bundle exec ruby main.rb --async
```

### MongoDB

```powershell
docker compose -p web-data-collector -f additional/compose.yml up -d mongodb
bundle exec ruby main.rb additional/config/settings_mongodb.yml
```

У MongoDB Compass: адреса `mongodb://127.0.0.1:27018`, база `disney_movies`, колекція `movies`.

### Надсилання архіву

Запустіть сервіси:

```powershell
docker compose -p web-data-collector -f additional/compose.yml up -d redis mailpit
```

В окремому терміналі запустіть воркер Sidekiq; зупинка — `Ctrl+C`:

```powershell
bundle exec rake worker
```

В іншому терміналі поставте архів, створений основним запуском, у чергу:

```powershell
bundle exec ruby additional/enqueue_archive.rb output/movies.zip additional/config/settings_mailpit.yml
```

Лист із вкладенням переглядається в локальній скриньці [Mailpit](http://127.0.0.1:8025). Стан доставки — `output/mail_jobs/<ідентифікатор>/status.json`.

## Тестування

Без зовнішніх сервісів; інтеграційні тести MongoDB і пошти пропускаються:

```powershell
bundle exec rake test
```

Повний набір тестів:

```powershell
docker compose -p web-data-collector -f additional/compose.yml up -d mongodb redis mailpit
bundle exec rake test_all
```

## Результати роботи

Основний запуск створює:

| Результат | Шлях |
|---|---|
| SQLite | `data/movies.sqlite3` |
| Експорт | `output/movies.json`, `output/movies.csv`, `output/movies.yaml` |
| Зображення та маніфест | `output/images/` |
| Архів | `output/movies.zip` |
| Журнал | `logs/application.log` |

Приклад повторного запуску:

```text
Received records: 65
Valid records: 65
Saved records: 0
Database records: 65
Archive: output/movies.zip
Images downloaded: 0
Images cached: 65
Images missing: 0
Images failed: 0
```

Нових записів немає, бо вони вже збережені; зображення використано з кешу. Унікальність визначається за `url`. Кількість записів залежить від вмісту сторінки.
