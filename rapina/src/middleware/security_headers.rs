//! Opt-in response security headers.
//!
//! Policies that depend on an application's content or TLS deployment are
//! disabled by default and must be configured explicitly.

use http::HeaderValue;
use hyper::body::Incoming;
use hyper::{Request, Response};

use crate::context::RequestContext;
use crate::response::BoxBody;

use super::{BoxFuture, Middleware, Next};

/// Response headers to apply after the downstream handler runs.
///
/// The default sets `nosniff`, `DENY` framing and a referrer policy. CSP,
/// Permissions-Policy and HSTS need application- or deployment-specific values.
/// Use `HeaderValue` for custom policies so invalid header bytes are rejected
/// before the server starts. Set a field to `None` to omit it.
#[derive(Debug, Clone)]
pub struct SecurityHeadersConfig {
    pub content_type_options: Option<HeaderValue>,
    pub frame_options: Option<HeaderValue>,
    pub referrer_policy: Option<HeaderValue>,
    pub strict_transport_security: Option<HeaderValue>,
    pub content_security_policy: Option<HeaderValue>,
    pub permissions_policy: Option<HeaderValue>,
}

impl Default for SecurityHeadersConfig {
    fn default() -> Self {
        Self {
            content_type_options: Some(HeaderValue::from_static("nosniff")),
            frame_options: Some(HeaderValue::from_static("DENY")),
            referrer_policy: Some(HeaderValue::from_static("strict-origin-when-cross-origin")),
            strict_transport_security: None,
            content_security_policy: None,
            permissions_policy: None,
        }
    }
}

/// Applies configured security headers to ordinary and error responses.
///
/// Configured values replace matching headers set by a handler. The builder
/// places this middleware outside the stack during preparation.
#[derive(Debug, Clone)]
pub struct SecurityHeadersMiddleware {
    config: SecurityHeadersConfig,
}

impl SecurityHeadersMiddleware {
    pub fn new(config: SecurityHeadersConfig) -> Self {
        Self { config }
    }
}

impl Middleware for SecurityHeadersMiddleware {
    fn handle<'a>(
        &'a self,
        req: Request<Incoming>,
        _ctx: &'a RequestContext,
        next: Next<'a>,
    ) -> BoxFuture<'a, Response<BoxBody>> {
        Box::pin(async move {
            let mut response = next.run(req).await;
            let headers = response.headers_mut();
            let config = &self.config;
            for (name, value) in [
                ("x-content-type-options", &config.content_type_options),
                ("x-frame-options", &config.frame_options),
                ("referrer-policy", &config.referrer_policy),
                (
                    "strict-transport-security",
                    &config.strict_transport_security,
                ),
                ("content-security-policy", &config.content_security_policy),
                ("permissions-policy", &config.permissions_policy),
            ] {
                if let Some(value) = value {
                    headers.insert(name, value.clone());
                }
            }
            response
        })
    }
}
