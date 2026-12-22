//! ChatGPT plan session (Sign in with ChatGPT, open-source app flow).
//! The shell runs the browser sign-in and hands over the tokens; this keeps them fresh.
//! https://developers.openai.com/siwc/token-sharing-open-source

use crate::store::Store;
use serde_json::{Value, json};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

pub const ID: &str = "chatgpt";
const TOKEN_URL: &str = "https://auth.openai.com/api/accounts/oauth/token";
const REVOKE_URL: &str = "https://auth.openai.com/api/accounts/oauth/revoke";
const RESOURCE: &str = "https://api.openai.com/v1";
const SIGN_IN: &str = "Sign in to ChatGPT again in Settings → AI.";

/// Refresh tokens rotate, so two refreshes must never race.
static REFRESH: Mutex<()> = Mutex::new(());

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

fn field<'a>(session: &'a Value, key: &str) -> &'a str {
    session[key].as_str().unwrap_or("")
}

/// The account to show in the UI. Never a token.
pub fn account(session: &str) -> String {
    let v: Value = serde_json::from_str(session).unwrap_or_default();
    let email = field(&v, "email");
    if email.is_empty() { "Signed in".into() } else { email.into() }
}

/// Merge a refresh response into the saved session. The server replaces the refresh token each time.
fn merge(session: &mut Value, reply: &Value, now: u64) -> bool {
    let Some(access) = reply["access_token"].as_str() else { return false };
    session["access_token"] = json!(access);
    session["expires_at"] = json!(now + reply["expires_in"].as_u64().unwrap_or(3600));
    for k in ["refresh_token", "id_token", "scope"] {
        if reply[k].is_string() {
            session[k] = reply[k].clone();
        }
    }
    true
}

fn post_form(url: &str, form: &[(&str, &str)]) -> Result<(u16, Value), String> {
    let agent: ureq::Agent =
        ureq::Agent::config_builder().http_status_as_error(false).timeout_global(Some(Duration::from_secs(20))).build().into();
    let mut res = agent.post(url).send_form(form.iter().copied()).map_err(|e| format!("Can’t reach ChatGPT: {e}"))?;
    let status = res.status().as_u16();
    let body = res.body_mut().read_to_string().unwrap_or_default();
    Ok((status, serde_json::from_str(&body).unwrap_or_default()))
}

/// A valid access token, refreshed when it has under five minutes left. Empty when signed out.
pub fn token(store: &Store) -> Result<String, String> {
    let _guard = REFRESH.lock().unwrap_or_else(PoisonError::into_inner);
    let saved = store.key(ID);
    if saved.is_empty() {
        return Ok(String::new());
    }
    let mut session: Value = serde_json::from_str(&saved).map_err(|_| SIGN_IN.to_string())?;
    let expires = session["expires_at"].as_u64().unwrap_or(0);
    if expires > now() + 300 {
        return Ok(field(&session, "access_token").into());
    }
    let reply = post_form(
        TOKEN_URL,
        &[
            ("grant_type", "refresh_token"),
            ("client_id", field(&session, "client_id")),
            ("refresh_token", field(&session, "refresh_token")),
            ("resource", RESOURCE),
        ],
    );
    match reply {
        Ok((200, v)) if merge(&mut session, &v, now()) => {
            store.set_key(ID, &session.to_string())?;
            Ok(field(&session, "access_token").into())
        }
        // The refresh token is dead: only a new sign-in helps.
        Ok((400 | 401, _)) => {
            store.set_key(ID, "")?;
            Err(format!("Your ChatGPT session ended. {SIGN_IN}"))
        }
        // A network or server problem: the current token may still have a few minutes.
        _ if expires > now() => Ok(field(&session, "access_token").into()),
        Ok((status, _)) => Err(format!("ChatGPT couldn’t renew the session ({status}). Try again in a moment.")),
        Err(e) => Err(e),
    }
}

/// Forget the session here and revoke it at OpenAI. False when the revocation could not be confirmed.
pub fn sign_out(store: &Store) -> Result<bool, String> {
    let _guard = REFRESH.lock().unwrap_or_else(PoisonError::into_inner);
    let session: Value = serde_json::from_str(&store.key(ID)).unwrap_or_default();
    let revoked = post_form(
        REVOKE_URL,
        &[("token", field(&session, "refresh_token")), ("token_type_hint", "refresh_token"), ("client_id", field(&session, "client_id"))],
    )
    .is_ok_and(|(status, _)| status == 200);
    store.set_key(ID, "")?;
    Ok(revoked)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn refresh_rotates_tokens_and_keeps_the_account() {
        let mut s = json!({"access_token": "a", "refresh_token": "r", "client_id": "c", "email": "x@y.z", "expires_at": 1});
        assert!(merge(&mut s, &json!({"access_token": "a2", "refresh_token": "r2", "expires_in": 60}), 100));
        assert_eq!(s, json!({"access_token": "a2", "refresh_token": "r2", "client_id": "c", "email": "x@y.z", "expires_at": 160}));
        assert!(!merge(&mut s, &json!({"error": "invalid_grant"}), 100));
        assert_eq!(s["access_token"], "a2");
        assert_eq!(account(&s.to_string()), "x@y.z");
        assert_eq!(account("{}"), "Signed in");
    }
}
