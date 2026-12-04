package com.pomodoro408.config;

import com.zaxxer.hikari.HikariConfig;
import com.zaxxer.hikari.HikariDataSource;
import java.sql.Connection;
import java.sql.ResultSet;
import java.sql.Statement;
import javax.sql.DataSource;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.sqlite.SQLiteConfig;
import org.sqlite.SQLiteDataSource;

@Configuration
public class SqliteDataSourceConfig {

    private static final Logger log = LoggerFactory.getLogger(SqliteDataSourceConfig.class);

    @Bean
    public DataSource dataSource(
            @Value("${spring.datasource.url}") String jdbcUrl,
            @Value("${spring.datasource.hikari.pool-name:Pomodoro408SqlitePool}") String poolName) {
        SQLiteConfig sqliteConfig = new SQLiteConfig();
        sqliteConfig.enforceForeignKeys(true);
        sqliteConfig.setBusyTimeout(5000);
        sqliteConfig.setTransactionMode(SQLiteConfig.TransactionMode.IMMEDIATE);
        sqliteConfig.setSynchronous(SQLiteConfig.SynchronousMode.NORMAL);

        SQLiteDataSource sqliteDataSource = new SQLiteDataSource(sqliteConfig);
        sqliteDataSource.setUrl(jdbcUrl);

        HikariConfig hikariConfig = new HikariConfig();
        hikariConfig.setDataSource(sqliteDataSource);
        hikariConfig.setMaximumPoolSize(1);
        hikariConfig.setMinimumIdle(1);
        hikariConfig.setPoolName(poolName);

        HikariDataSource hikariDataSource = new HikariDataSource(hikariConfig);
        enableWalMode(hikariDataSource, jdbcUrl);
        return hikariDataSource;
    }

    private void enableWalMode(HikariDataSource dataSource, String jdbcUrl) {
        try (Connection connection = dataSource.getConnection();
                Statement statement = connection.createStatement();
                ResultSet rs = statement.executeQuery("PRAGMA journal_mode = WAL")) {
            String mode = rs.next() ? rs.getString(1) : "";
            boolean inMemory = jdbcUrl != null && jdbcUrl.contains(":memory:");
            if (!inMemory && !"wal".equalsIgnoreCase(mode)) {
                dataSource.close();
                throw new IllegalStateException("Expected SQLite journal_mode=wal, got: " + mode);
            }
            log.info("SQLite initialized with journal_mode={}", mode);
        } catch (IllegalStateException ex) {
            throw ex;
        } catch (Exception ex) {
            dataSource.close();
            throw new IllegalStateException("Failed to initialize SQLite WAL mode", ex);
        }
    }
}
