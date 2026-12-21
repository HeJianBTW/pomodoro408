package com.pomodoro408.security;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ApiException;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.config.AppProperties;
import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.PublicKey;
import java.security.Signature;
import java.security.spec.RSAPublicKeySpec;
import java.time.Duration;
import java.time.Instant;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Component;

@Component
public class HttpAppleIdentityTokenVerifier implements AppleIdentityTokenVerifier {
    private static final Logger log = LoggerFactory.getLogger(HttpAppleIdentityTokenVerifier.class);
    private static final URI APPLE_JWKS_URI = URI.create("https://appleid.apple.com/auth/keys");
    private static final String APPLE_ISSUER = "https://appleid.apple.com";
    private static final Duration CACHE_TTL = Duration.ofHours(6);

    private final ObjectMapper objectMapper;
    private final AppProperties appProperties;
    private final HttpClient httpClient;

    private volatile Map<String, PublicKey> cachedKeys = Map.of();
    private volatile Instant keysFetchedAt = Instant.EPOCH;

    public HttpAppleIdentityTokenVerifier(ObjectMapper objectMapper, AppProperties appProperties) {
        this.objectMapper = objectMapper;
        this.appProperties = appProperties;
        this.httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(10))
                .build();
    }

    @Override
    public AppleClaims verify(String identityToken) {
        if (identityToken == null || identityToken.isBlank()) {
            throw new ApiException(HttpStatus.BAD_REQUEST, ErrorCode.VALIDATION_ERROR, "Apple identityToken 不能为空");
        }
        String[] parts = identityToken.trim().split("\\.");
        if (parts.length != 3) {
            throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 登录凭据格式无效");
        }
        try {
            JsonNode header = objectMapper.readTree(base64UrlDecode(parts[0]));
            JsonNode payload = objectMapper.readTree(base64UrlDecode(parts[1]));
            byte[] signatureBytes = base64UrlDecode(parts[2]);

            String alg = header.path("alg").asText("");
            String kid = header.path("kid").asText("");
            if (!"RS256".equals(alg) || kid.isBlank()) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "不支持的 Apple 签名算法");
            }

            PublicKey publicKey = resolveKey(kid);
            if (publicKey == null) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "未找到对应的 Apple 公钥");
            }

            Signature verifier = Signature.getInstance("SHA256withRSA");
            verifier.initVerify(publicKey);
            verifier.update((parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII));
            if (!verifier.verify(signatureBytes)) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 登录签名校验失败");
            }

            String iss = payload.path("iss").asText("");
            if (!APPLE_ISSUER.equals(iss)) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 签发者不匹配");
            }

            long exp = payload.path("exp").asLong(0);
            if (exp <= Instant.now().getEpochSecond() - 60) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 登录凭据已过期");
            }

            String aud = payload.path("aud").asText("");
            List<String> allowed = appProperties.getApple().getAllowedAudiences();
            if (!allowed.isEmpty() && !allowed.contains(aud)) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 应用标识不匹配");
            }

            String sub = payload.path("sub").asText("");
            if (sub.isBlank()) {
                throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 用户标识缺失");
            }

            String email = payload.hasNonNull("email") ? payload.path("email").asText("").trim() : null;
            if (email != null && email.isEmpty()) {
                email = null;
            }
            boolean emailVerified = payload.path("email_verified").asBoolean(false)
                    || "true".equalsIgnoreCase(payload.path("email_verified").asText(""));
            return new AppleClaims(sub, email, emailVerified);
        } catch (ApiException ex) {
            throw ex;
        } catch (Exception ex) {
            log.warn("Apple identityToken verification error: {}", ex.getMessage());
            throw new ApiException(HttpStatus.UNAUTHORIZED, ErrorCode.UNAUTHORIZED, "Apple 登录校验失败");
        }
    }

    private PublicKey resolveKey(String kid) throws Exception {
        if (Instant.now().isAfter(keysFetchedAt.plus(CACHE_TTL)) || !cachedKeys.containsKey(kid)) {
            refreshKeys();
        }
        return cachedKeys.get(kid);
    }

    private synchronized void refreshKeys() throws Exception {
        HttpRequest req = HttpRequest.newBuilder(APPLE_JWKS_URI)
                .timeout(Duration.ofSeconds(10))
                .GET()
                .build();
        HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString());
        if (resp.statusCode() < 200 || resp.statusCode() >= 300) {
            throw new IllegalStateException("Apple JWKS returned HTTP " + resp.statusCode());
        }
        JsonNode root = objectMapper.readTree(resp.body());
        JsonNode keys = root.path("keys");
        Map<String, PublicKey> parsed = new HashMap<>();
        KeyFactory kf = KeyFactory.getInstance("RSA");
        for (JsonNode keyNode : keys) {
            String kid = keyNode.path("kid").asText("");
            String n = keyNode.path("n").asText("");
            String e = keyNode.path("e").asText("");
            if (kid.isBlank() || n.isBlank() || e.isBlank()) {
                continue;
            }
            BigInteger modulus = new BigInteger(1, base64UrlDecode(n));
            BigInteger exponent = new BigInteger(1, base64UrlDecode(e));
            parsed.put(kid, kf.generatePublic(new RSAPublicKeySpec(modulus, exponent)));
        }
        if (!parsed.isEmpty()) {
            cachedKeys = Map.copyOf(parsed);
            keysFetchedAt = Instant.now();
        }
    }

    private static byte[] base64UrlDecode(String raw) {
        return Base64.getUrlDecoder().decode(raw);
    }
}
