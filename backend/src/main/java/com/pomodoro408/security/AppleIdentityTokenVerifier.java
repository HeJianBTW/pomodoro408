package com.pomodoro408.security;

public interface AppleIdentityTokenVerifier {
    record AppleClaims(String sub, String email, boolean emailVerified) {}

    AppleClaims verify(String identityToken);
}
