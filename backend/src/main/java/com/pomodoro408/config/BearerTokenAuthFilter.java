package com.pomodoro408.config;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.pomodoro408.api.ErrorCode;
import com.pomodoro408.api.ErrorResponse;
import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.AuthService;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.Map;
import java.util.Optional;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.http.MediaType;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.util.UrlPathHelper;

@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class BearerTokenAuthFilter extends OncePerRequestFilter {

    private static final Logger log = LoggerFactory.getLogger(BearerTokenAuthFilter.class);
    private static final String BEARER_PREFIX = "Bearer ";

    private final AppProperties appProperties;
    private final AuthService authService;
    private final ObjectMapper objectMapper;
    private final UrlPathHelper urlPathHelper = new UrlPathHelper();

    public BearerTokenAuthFilter(
            AppProperties appProperties, AuthService authService, ObjectMapper objectMapper) {
        this.appProperties = appProperties;
        this.authService = authService;
        this.objectMapper = objectMapper;
    }

    @Override
    protected void doFilterInternal(
            HttpServletRequest request, HttpServletResponse response, FilterChain filterChain)
            throws ServletException, IOException {
        String path = urlPathHelper.getPathWithinApplication(request);
        if ("GET".equalsIgnoreCase(request.getMethod()) && "/actuator/health".equals(path)) {
            filterChain.doFilter(request, response);
            return;
        }
        if (isPublicAuthPath(request.getMethod(), path)) {
            filterChain.doFilter(request, response);
            return;
        }
        if (!requiresAuth(path)) {
            filterChain.doFilter(request, response);
            return;
        }

        String authHeader = request.getHeader("Authorization");
        if (authHeader == null || !authHeader.startsWith(BEARER_PREFIX)) {
            rejectUnauthorized(request, path, response);
            return;
        }

        String providedToken = authHeader.substring(BEARER_PREFIX.length());
        String resolvedUserId = resolveAuthenticatedUser(providedToken, path);
        if (resolvedUserId == null) {
            rejectUnauthorized(request, path, response);
            return;
        }

        try {
            UserContext.set(resolvedUserId);
            filterChain.doFilter(request, response);
        } finally {
            UserContext.clear();
        }
    }

    private String resolveAuthenticatedUser(String providedToken, String path) {
        if (providedToken == null || providedToken.isBlank()) {
            return null;
        }
        String configuredToken = appProperties.getApiToken();
        if (configuredToken != null
                && !configuredToken.isBlank()
                && MessageDigest.isEqual(
                        configuredToken.getBytes(StandardCharsets.UTF_8),
                        providedToken.getBytes(StandardCharsets.UTF_8))) {
            return UserContext.OWNER_USER_ID;
        }
        // MCP endpoints remain owner-token only unless explicitly authenticated via user session
        if (path.equals("/mcp") || path.startsWith("/mcp/")) {
            return null;
        }
        Optional<String> userId = authService.authenticateSessionToken(providedToken);
        return userId.orElse(null);
    }

    private boolean isPublicAuthPath(String method, String path) {
        if (!"POST".equalsIgnoreCase(method)) {
            return false;
        }
        return "/api/v1/auth/apple".equals(path)
                || "/api/v1/auth/register".equals(path)
                || "/api/v1/auth/login".equals(path);
    }

    private boolean requiresAuth(String path) {
        return path.equals("/mcp")
                || path.startsWith("/mcp/")
                || path.equals("/api/v1")
                || path.startsWith("/api/v1/");
    }

    private void rejectUnauthorized(
            HttpServletRequest request, String path, HttpServletResponse response) throws IOException {
        log.warn("Rejected unauthorized request: {} {}", request.getMethod(), path);
        response.setStatus(HttpServletResponse.SC_UNAUTHORIZED);
        response.setContentType(MediaType.APPLICATION_JSON_VALUE);
        response.setCharacterEncoding(StandardCharsets.UTF_8.name());
        ErrorResponse body = ErrorResponse.of(
                ErrorCode.UNAUTHORIZED, "Missing or invalid Bearer token", Map.of());
        objectMapper.writeValue(response.getOutputStream(), body);
    }
}
