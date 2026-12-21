import AuthenticationServices
import SwiftUI

struct AccountAuthSheet: View {
    @Environment(AppCoordinator.self) private var coordinator
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    enum Mode: String, CaseIterable {
        case login = "邮箱登录"
        case register = "邮箱注册"
    }

    @State private var mode: Mode = .login
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                MonolithCanvasBackground()

                ScrollView {
                    VStack(spacing: 22) {
                        VStack(spacing: 8) {
                            Text("Sumı")
                                .font(.system(size: 34, weight: .semibold, design: .serif))
                                .italic()
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "sparkle")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(MonolithPalette.accent(for: colorScheme))
                                        .offset(x: 10, y: 2)
                                }

                            Text("登录云端账户，开启跨设备同步与 AI 伴学")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.top, 10)

                        // Native Sign in with Apple button
                        SignInWithAppleButton(.continue) { request in
                            request.requestedScopes = [.fullName, .email]
                        } onCompletion: { result in
                            handleAppleResult(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: 52)
                        .clipShape(Capsule())
                        .disabled(isSubmitting)

                        HStack(spacing: 12) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.1))
                                .frame(height: 0.75)
                            Text("或使用邮箱")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                            Rectangle()
                                .fill(Color.primary.opacity(0.1))
                                .frame(height: 0.75)
                        }

                        VStack(spacing: 14) {
                            Picker("方式", selection: $mode) {
                                ForEach(Mode.allCases, id: \.self) { item in
                                    Text(item.rawValue).tag(item)
                                }
                            }
                            .pickerStyle(.segmented)

                            if mode == .register {
                                TextField("昵称（选填）", text: $displayName)
                                    .textContentType(.nickname)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            TextField("邮箱地址", text: $email)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            SecureField("密码（至少 6 位）", text: $password)
                                .textContentType(mode == .register ? .newPassword : .password)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.footnote)
                                    .foregroundStyle(.red)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }

                            Button {
                                submitEmailAuth()
                            } label: {
                                HStack(spacing: 8) {
                                    if isSubmitting {
                                        ProgressView()
                                            .tint(colorScheme == .dark ? Color.black : Color.white)
                                    }
                                    Text(mode == .login ? "登录" : "创建账户并登录")
                                        .font(.headline)
                                }
                                .frame(maxWidth: .infinity)
                                .frame(height: 50)
                                .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                                .background(
                                    Capsule().fill(colorScheme == .dark ? Color.white : Color(red: 0.09, green: 0.09, blue: 0.11))
                                )
                            }
                            .buttonStyle(.plain)
                            .disabled(isSubmitting || email.trimmingCharacters(in: .whitespaces).isEmpty || password.count < 6)
                            .opacity((email.trimmingCharacters(in: .whitespaces).isEmpty || password.count < 6) ? 0.5 : 1)
                        }
                        .padding(18)
                        .monolithGlassCard(cornerRadius: 22)

                        Text("AI 密钥已由云端统一托管，无需自行配置。登录后即可使用拍照识图、自动视觉复习卡、Sumi 答疑与知识脉络。")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 8)
                    }
                    .padding(22)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后再说") { dismiss() }
                        .disabled(isSubmitting)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(isSubmitting)
    }

    private func handleAppleResult(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                errorMessage = "未能获取 Apple 登录凭据，请重试"
                return
            }
            var parts: [String] = []
            if let family = credential.fullName?.familyName, !family.isEmpty { parts.append(family) }
            if let given = credential.fullName?.givenName, !given.isEmpty { parts.append(given) }
            let fullName = parts.isEmpty ? nil : parts.joined()

            isSubmitting = true
            errorMessage = nil
            Task {
                let err = await coordinator.signInWithApple(identityToken: identityToken, displayName: fullName)
                isSubmitting = false
                if let err {
                    errorMessage = err
                } else {
                    dismiss()
                }
            }
        case .failure(let error):
            let nsErr = error as NSError
            if nsErr.domain == ASAuthorizationError.errorDomain,
               nsErr.code == ASAuthorizationError.canceled.rawValue {
                return
            }
            if nsErr.domain == ASAuthorizationError.errorDomain,
               nsErr.code == ASAuthorizationError.unknown.rawValue {
                errorMessage = "当前设备或签名证书暂不支持 Apple 登录，请使用下方邮箱登录。"
            } else {
                errorMessage = "Apple 登录失败：\(error.localizedDescription)"
            }
        }
    }

    private func submitEmailAuth() {
        isSubmitting = true
        errorMessage = nil
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let err: String?
            if mode == .login {
                err = await coordinator.signInWithEmail(email: trimmedEmail, password: password)
            } else {
                err = await coordinator.registerWithEmail(
                    email: trimmedEmail,
                    password: password,
                    displayName: trimmedName.isEmpty ? nil : trimmedName
                )
            }
            isSubmitting = false
            if let err {
                errorMessage = err
            } else {
                dismiss()
            }
        }
    }
}
