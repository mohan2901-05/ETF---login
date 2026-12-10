package com.etfloans.backend.config;

import com.etfloans.backend.model.UserSessions;
import com.etfloans.backend.service.OtpAuthenticationService;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.http.HttpHeaders;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.filter.OncePerRequestFilter;
import org.springframework.web.servlet.HandlerExceptionResolver;

import java.io.IOException;
import java.util.List;

final class BearerSessionFilter extends OncePerRequestFilter {
    private final OtpAuthenticationService authentication;
    private final HandlerExceptionResolver exceptions;

    BearerSessionFilter(OtpAuthenticationService authentication, HandlerExceptionResolver exceptions) {
        this.authentication = authentication;
        this.exceptions = exceptions;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request, HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {
        var authorization = request.getHeader(HttpHeaders.AUTHORIZATION);
        if (authorization == null || !authorization.startsWith("Bearer ")) {
            chain.doFilter(request, response);
            return;
        }
        UserSessions session;
        try {
            session = authentication.validateSession(authorization);
        } catch (RuntimeException error) {
            if (!DatabaseAvailability.isUnavailable(error) || exceptions.resolveException(request, response, null, error) == null) {
                throw error;
            }
            return;
        }
        if (session != null) {
            request.setAttribute("etf.sessionId", session.getSessionId());
            var context = SecurityContextHolder.createEmptyContext();
            context.setAuthentication(UsernamePasswordAuthenticationToken.authenticated(
                    session.getUserId(), null, List.of()));
            SecurityContextHolder.setContext(context);
        }
        chain.doFilter(request, response);
    }
}
