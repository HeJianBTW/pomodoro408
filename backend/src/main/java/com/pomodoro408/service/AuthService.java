package com.pomodoro408.service;

import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.domain.UtcTime;
import com.pomodoro408.security.AppleIdentityTokenVerifier;
import com.pomodoro408.security.AppleIdentityTokenVerifier.AppleClaims;
import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.AiUsageService.UsageSummary;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.HexFormat;
import java.util.Locale;
import java.util.Optional;
import java.util.UUID;
import java.util.regex.Pattern;
import javax.crypto.SecretKeyFactory;
import javax.crypto.spec.PBEKeySpec;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

@Service
public class AuthService {
    private static final Duration SESSION_TTL = Duration.ofDays(90);
    private static final int PBKDF2_ITERATIONS = 120_000;
    private static final int PBKDF2_KEY_BITS = 256;
    private static final Pattern EMAIL_PATTERN =
            Pattern.compile("^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}$");

    private final JdbcClient jdbcClient;
    private final AppleIdentityTokenVerifier appleVerifier;
    private final AiUsageService aiUsageService;
    private final SecureRandom secureRandom = new SecureRandom();

    public AuthService(
            JdbcClient jdbcClient,
            AppleIdentityTokenVerifier appleVerifier,
            AiUsageService aiUsageService) {
        this.jdbcClient = jdbcClient;
        this.appleVerifier = appleVerifier;
        this.aiUsageService = aiUsageService;
    }

    public record UserAccount(
            String id,
            String appleSub,
            String email,
            String displayName,
            String role,
            String tier,
            int dailyQuota,
            String createdAt) {}

    public record AuthResult(
            String accessToken,
            String expiresAt,
            boolean claimedLegacyOwner,
            UserProfileResponse user) {}

    public record UserProfileResponse(
            String id,
            String email,
            String displayName,
            String role,
            String tier,
            boolean appleLinked,
            UsageSummary usage) {}

    @Transactional
    public AuthResult loginWithApple(String identityToken, String displayName, String deviceName) {
        AppleClaims claims = appleVerifier.verify(identityToken);
        String now = UtcTime.nowString();
        String cleanEmail = normalizeEmailOrNull(claims.email());
        String cleanName = normalizeDisplayName(displayName, cleanEmail);

        Optional<UserAccount> existingBySub = findUserByAppleSub(claims.sub());
        boolean claimedOwner = false;
        UserAccount user;
        if (existingBySub.isPresent()) {
            user = existingBySub.get();
            jdbcClient.sql("""
                            UPDATE users
                            SET email = COALESCE(:email, email),
                                display_name = CASE WHEN (:name IS NOT NULL AND (display_name IS NULL OR display_name = '' OR display_name = 'Owner')) THEN :name ELSE display_name END,
                                updated_at = :now,
                                last_login_at = :now
                            WHERE id = :id
                            """)
                    .param("email", cleanEmail)
                    .param("name", cleanName)
                    .param("now", now)
                    .param("id", user.id())
                    .update();
            user = findUserById(user.id()).orElseThrow();
        } else if (cleanEmail != null && findUserByEmail(cleanEmail).isPresent()) {
            // Link Apple sub to an existing email account
            UserAccount byEmail = findUserByEmail(cleanEmail).orElseThrow();
            jdbcClient.sql("""
                            UPDATE users
                            SET apple_sub = :sub,
                                display_name = COALESCE(NULLIF(display_name, ''), :name),
                                updated_at = :now,
                                last_login_at = :now
                            WHERE id = :id
                            """)
                    .param("sub", claims.sub())
                    .param("name", cleanName)
                    .param("now", now)
                    .param("id", byEmail.id())
                    .update();
            user = findUserById(byEmail.id()).orElseThrow();
        } else if (isLegacyOwnerUnclaimed()) {
            // First user automatically claims the legacy owner account & all historical data
            jdbcClient.sql("""
                            UPDATE users
                            SET apple_sub = :sub,
                                email = :email,
                                display_name = COALESCE(:name, display_name),
                                updated_at = :now,
                                last_login_at = :now
                            WHERE id = :ownerId
                            """)
                    .param("sub", claims.sub())
                    .param("email", cleanEmail)
                    .param("name", cleanName)
                    .param("now", now)
                    .param("ownerId", UserContext.OWNER_USER_ID)
                    .update();
            claimedOwner = true;
            user = findUserById(UserContext.OWNER_USER_ID).orElseThrow();
        } else {
            String newId = UUID.randomUUID().toString();
            jdbcClient.sql("""
                            INSERT INTO users (id, apple_sub, email, display_name, role, tier, daily_quota, created_at, updated_at, last_login_at)
                            VALUES (:id, :sub, :email, :name, 'USER', 'FREE', -1, :now, :now, :now)
                            """)
                    .param("id", newId)
                    .param("sub", claims.sub())
                    .param("email", cleanEmail)
                    .param("name", cleanName == null ? "Sumi 用户" : cleanName)
                    .param("now", now)
                    .update();
            user = findUserById(newId).orElseThrow();
        }

        return issueSession(user, deviceName, claimedOwner);
    }

    @Transactional
    public AuthResult registerWithEmail(String rawEmail, String password, String displayName, String deviceName) {
        String email = requireValidEmail(rawEmail);
        requireValidPassword(password);
        if (findUserByEmail(email).isPresent()) {
            throw new ApiException(HttpStatus.CONFLICT, ErrorCode.IDEMPOTENCY_CONFLICT, "该邮箱已注册，请直接登录");
        }

        String now = UtcTime.nowString();
        String passwordHash = hashPassword(password);
        String cleanName = normalizeDisplayName(displayName, email);
        boolean claimedOwner = false;
        UserAccount user;

        if (isLegacyOwnerUnclaimed()) {
            jdbcClient.sql("""
                            UPDATE users
                            SET email = :email,
                                password_hash = :passwordHash,
                                display_name = COALESCE(:name, display_name),
                                updated_at = :now,
                                last_login_at = :now
                            WHERE id = :ownerId
                            """)
                    .param("email", email)
                    .param("passwordHash", passwordHash)
                    .param("name", cleanName)
                    .param("now", now)
                    .param("ownerId", UserContext.OWNER_USER_ID)
                    .update();
            claimedOwner = true;
            user = findUserById(UserContext.OWNER_USER_ID).orElseThrow();
        } else {
            String newId = UUID.randomUUID().toString();
            jdbcClient.sql("""
                            INSERT INTO users (id, email, password_hash, display_name, role, tier, daily_quota, created_at, updated_at, last_login_at)
                            VALUES (:id, :email, :passwordHash, :name, 'USER', 'FREE', -1, :now, :now, :now)
                            """)
                    .param("id", newId)
                    .param("email", email)
                    .param("passwordHash", passwordHash)
                    .param("name", cleanName == null ? email.substring(0, email.indexOf('@')) : cleanName)
                    .param("now", now)
                    .update();
            user = findUserById(newId).orElseThrow();
        }

        return issueSession(user, deviceName, claimedOwner);
    }

    @Transactional
    public AuthResult loginWithEmail(String rawEmail, String password, String deviceName) {
        String email = requireValidEmail(rawEmail);
        if (password == null || password.isEmpty()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "密码不能为空");
        }

        Optional<PasswordRecord> record = jdbcClient.sql("SELECT id, password_hash FROM users WHERE email = :email")
                .param("email", email)
                .query((rs, rowNum) -> new PasswordRecord(rs.getString("id"), rs.getString("password_hash")))
                .optional();
        if (record.isEmpty() || record.get().passwordHash() == null || !verifyPassword(password, record.get().passwordHash())) {
            throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "邮箱或密码不正确");
        }

        String now = UtcTime.nowString();
        jdbcClient.sql("UPDATE users SET last_login_at = :now, updated_at = :now WHERE id = :id")
                .param("now", now)
                .param("id", record.get().id())
                .update();

        UserAccount user = findUserById(record.get().id()).orElseThrow();
        return issueSession(user, deviceName, false);
    }

    public Optional<String> authenticateSessionToken(String rawToken) {
        if (rawToken == null || rawToken.isBlank()) {
            return Optional.empty();
        }
        String tokenHash = sha256Hex(rawToken);
        Optional<SessionRow> row = jdbcClient.sql("""
                        SELECT user_id, expires_at FROM user_sessions WHERE token_hash = :hash
                        """)
                .param("hash", tokenHash)
                .query((rs, rowNum) -> new SessionRow(rs.getString("user_id"), rs.getString("expires_at")))
                .optional();
        if (row.isEmpty()) {
            return Optional.empty();
        }
        Instant expiresAt = Instant.parse(row.get().expiresAt());
        if (expiresAt.isBefore(Instant.now())) {
            jdbcClient.sql("DELETE FROM user_sessions WHERE token_hash = :hash")
                    .param("hash", tokenHash)
                    .update();
            return Optional.empty();
        }
        return Optional.of(row.get().userId());
    }

    public void logout(String rawToken) {
        if (rawToken == null || rawToken.isBlank()) {
            return;
        }
        jdbcClient.sql("DELETE FROM user_sessions WHERE token_hash = :hash")
                .param("hash", sha256Hex(rawToken))
                .update();
    }

    public UserProfileResponse getProfile(String userId) {
        UserAccount user = findUserById(userId)
                .orElseThrow(() -> ApiException.notFound("User not found"));
        return toProfile(user);
    }

    private AuthResult issueSession(UserAccount user, String deviceName, boolean claimedOwner) {
        byte[] rawBytes = new byte[32];
        secureRandom.nextBytes(rawBytes);
        String rawToken = "p408_" + Base64.getUrlEncoder().withoutPadding().encodeToString(rawBytes);
        String tokenHash = sha256Hex(rawToken);
        Instant now = Instant.now();
        String nowStr = now.toString();
        String expiresStr = now.plus(SESSION_TTL).toString();
        String safeDevice = deviceName == null ? null : deviceName.trim();
        if (safeDevice != null && safeDevice.length() > 100) {
            safeDevice = safeDevice.substring(0, 100);
        }

        jdbcClient.sql("""
                        INSERT INTO user_sessions (token_hash, user_id, device_name, created_at, expires_at, last_used_at)
                        VALUES (:hash, :userId, :deviceName, :now, :expiresAt, :now)
                        """)
                .param("hash", tokenHash)
                .param("userId", user.id())
                .param("deviceName", safeDevice)
                .param("now", nowStr)
                .param("expiresAt", expiresStr)
                .update();

        return new AuthResult(rawToken, expiresStr, claimedOwner, toProfile(user));
    }

    private UserProfileResponse toProfile(UserAccount user) {
        UsageSummary usage = aiUsageService.getSummary(user.id());
        return new UserProfileResponse(
                user.id(),
                user.email(),
                user.displayName(),
                user.role(),
                user.tier(),
                user.appleSub() != null && !user.appleSub().isBlank(),
                usage);
    }

    private boolean isLegacyOwnerUnclaimed() {
        return jdbcClient.sql("""
                        SELECT 1 FROM users
                        WHERE id = :ownerId AND apple_sub IS NULL AND email IS NULL
                        LIMIT 1
                        """)
                .param("ownerId", UserContext.OWNER_USER_ID)
                .query(Integer.class)
                .optional()
                .isPresent();
    }

    private Optional<UserAccount> findUserById(String id) {
        return jdbcClient.sql("SELECT * FROM users WHERE id = :id")
                .param("id", id)
                .query(this::mapUser)
                .optional();
    }

    private Optional<UserAccount> findUserByAppleSub(String appleSub) {
        return jdbcClient.sql("SELECT * FROM users WHERE apple_sub = :sub")
                .param("sub", appleSub)
                .query(this::mapUser)
                .optional();
    }

    private Optional<UserAccount> findUserByEmail(String email) {
        return jdbcClient.sql("SELECT * FROM users WHERE email = :email")
                .param("email", email)
                .query(this::mapUser)
                .optional();
    }

    private UserAccount mapUser(ResultSet rs, int rowNum) throws SQLException {
        return new UserAccount(
                rs.getString("id"),
                rs.getString("apple_sub"),
                rs.getString("email"),
                rs.getString("display_name"),
                rs.getString("role"),
                rs.getString("tier"),
                rs.getInt("daily_quota"),
                rs.getString("created_at"));
    }

    private static String requireValidEmail(String rawEmail) {
        String email = normalizeEmailOrNull(rawEmail);
        if (email == null || !EMAIL_PATTERN.matcher(email).matches()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "请输入有效的邮箱地址");
        }
        return email;
    }

    private static String normalizeEmailOrNull(String rawEmail) {
        if (rawEmail == null) {
            return null;
        }
        String trimmed = rawEmail.trim().toLowerCase(Locale.ROOT);
        return trimmed.isEmpty() ? null : trimmed;
    }

    private static String normalizeDisplayName(String displayName, String email) {
        if (displayName != null) {
            String trimmed = displayName.trim();
            if (!trimmed.isEmpty()) {
                return trimmed.length() > 60 ? trimmed.substring(0, 60) : trimmed;
            }
        }
        if (email != null && email.contains("@")) {
            return email.substring(0, email.indexOf('@'));
        }
        return null;
    }

    private static void requireValidPassword(String password) {
        if (password == null || password.length() < 6 || password.length() > 128) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "密码长度需在 6–128 位之间");
        }
    }

    private String hashPassword(String password) {
        byte[] salt = new byte[16];
        secureRandom.nextBytes(salt);
        byte[] derived = pbkdf2(password, salt, PBKDF2_ITERATIONS);
        return "pbkdf2$" + PBKDF2_ITERATIONS + "$"
                + Base64.getEncoder().encodeToString(salt) + "$"
                + Base64.getEncoder().encodeToString(derived);
    }

    private static boolean verifyPassword(String password, String stored) {
        String[] parts = stored.split("\\$");
        if (parts.length != 4 || !"pbkdf2".equals(parts[0])) {
            return false;
        }
        int iterations = Integer.parseInt(parts[1]);
        byte[] salt = Base64.getDecoder().decode(parts[2]);
        byte[] expected = Base64.getDecoder().decode(parts[3]);
        byte[] actual = pbkdf2(password, salt, iterations);
        return MessageDigest.isEqual(expected, actual);
    }

    private static byte[] pbkdf2(String password, byte[] salt, int iterations) {
        try {
            PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), salt, iterations, PBKDF2_KEY_BITS);
            SecretKeyFactory skf = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256");
            return skf.generateSecret(spec).getEncoded();
        } catch (Exception ex) {
            throw new IllegalStateException("PBKDF2 error", ex);
        }
    }

    private static String sha256Hex(String input) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            return HexFormat.of().formatHex(md.digest(input.getBytes(StandardCharsets.UTF_8)));
        } catch (Exception ex) {
            throw new IllegalStateException("SHA-256 unavailable", ex);
        }
    }

    private record PasswordRecord(String id, String passwordHash) {}

    private record SessionRow(String userId, String expiresAt) {}
}
