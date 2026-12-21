package com.pomodoro408.api;

import com.pomodoro408.security.UserContext;
import com.pomodoro408.service.AuthService;
import com.pomodoro408.service.AuthService.AuthResult;
import com.pomodoro408.service.AuthService.UserProfileResponse;
import jakarta.servlet.http.HttpServletRequest;
import java.util.Map;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/v1/auth")
public class AuthController {
    private static final String BEARER_PREFIX = "Bearer ";

    private final AuthService authService;

    public AuthController(AuthService authService) {
        this.authService = authService;
    }

    public record AppleLoginRequest(String identityToken, String displayName, String deviceName) {}

    public record EmailAuthRequest(String email, String password, String displayName, String deviceName) {}

    @PostMapping("/apple")
    public AuthResult loginWithApple(@RequestBody AppleLoginRequest request) {
        if (request == null) {
            throw ApiException.validation("Request body is required");
        }
        return authService.loginWithApple(request.identityToken(), request.displayName(), request.deviceName());
    }

    @PostMapping("/register")
    public AuthResult registerWithEmail(@RequestBody EmailAuthRequest request) {
        if (request == null) {
            throw ApiException.validation("Request body is required");
        }
        return authService.registerWithEmail(
                request.email(), request.password(), request.displayName(), request.deviceName());
    }

    @PostMapping("/login")
    public AuthResult loginWithEmail(@RequestBody EmailAuthRequest request) {
        if (request == null) {
            throw ApiException.validation("Request body is required");
        }
        return authService.loginWithEmail(request.email(), request.password(), request.deviceName());
    }

    @GetMapping("/me")
    public UserProfileResponse me() {
        return authService.getProfile(UserContext.currentUserId());
    }

    @PostMapping("/logout")
    public Map<String, Object> logout(HttpServletRequest request) {
        String header = request.getHeader("Authorization");
        if (header != null && header.startsWith(BEARER_PREFIX)) {
            authService.logout(header.substring(BEARER_PREFIX.length()));
        }
        return Map.of("ok", true);
    }
}
