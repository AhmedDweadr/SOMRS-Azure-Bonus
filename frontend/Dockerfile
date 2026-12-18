FROM composer:2 AS vendor
WORKDIR /app
COPY composer.json ./
RUN composer install --no-dev --no-interaction --prefer-dist --optimize-autoloader --ignore-platform-reqs

FROM php:8.3-apache
RUN docker-php-ext-install mysqli pdo pdo_mysql \
    && mkdir -p /var/www/uploads \
    && chown www-data:www-data /var/www/uploads
COPY php.ini /usr/local/etc/php/conf.d/somrs.ini
COPY --from=vendor /app/vendor /var/www/vendor
COPY public/ /var/www/html/
HEALTHCHECK --interval=10s --timeout=5s --retries=5 \
  CMD php -r "exit(@file_get_contents('http://127.0.0.1/health.php')===false?1:0);"
EXPOSE 80
