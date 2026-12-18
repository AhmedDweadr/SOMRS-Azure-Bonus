FROM mysql:8.0
COPY init.sql /docker-entrypoint-initdb.d/init.sql
COPY my.cnf /etc/mysql/conf.d/somrs.cnf
EXPOSE 3306
