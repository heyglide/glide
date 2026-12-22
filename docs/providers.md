# AI providers

Glide uses your own account with an AI provider. Connect one during setup or in **Settings → AI**:

- **ChatGPT**: sign in with the browser and use your ChatGPT plan. This is OpenAI's [Sign in with ChatGPT](https://developers.openai.com/siwc/token-sharing-open-source) for open-source apps, currently a preview. Requests count toward your plan; review or limit them in [ChatGPT settings](https://chatgpt.com/settings/usage).
- **Claude**: paste an API key from the Claude Console. Anthropic [doesn't allow](https://code.claude.com/docs/en/legal-and-compliance) other apps to use a Claude subscription, so Pro and Max plans can't be connected.
- **OpenRouter**: sign in with the browser, or paste a key. Includes Claude, GPT and many other models.
- **Everything else**: paste a key.

Keys and sign-ins are stored in your login Keychain. The UI shows only a masked hint, or your ChatGPT account's email.

Every provider needs a model that accepts images and supports tool calling.

| Provider | Format | Base URL | Default model |
|---|---|---|---|
| OpenRouter | OpenAI | `https://openrouter.ai/api/v1` | `anthropic/claude-sonnet-4.5` |
| OpenAI | OpenAI | `https://api.openai.com/v1` | `gpt-4.1` |
| ChatGPT (plan) | OpenAI Responses | `https://api.openai.com/v1` | `gpt-6.2-sol`, or the first model your plan lists |
| Claude | Anthropic | `https://api.anthropic.com/v1` | `claude-sonnet-5-5` |
| Google Gemini | OpenAI | `https://generativelanguage.googleapis.com/v1beta/openai` | `gemini-3.5-flash-lite` |
| NVIDIA NIM | OpenAI | `https://integrate.api.nvidia.com/v1` | `nvidia/nemotron-3-nano-omni-30b-a3b-reasoning` |
| Groq | OpenAI | `https://api.groq.com/openai/v1` | `meta-llama/llama-4-scout-17b-16e-instruct` |
| xAI | OpenAI | `https://api.x.ai/v1` | `grok-4` |
| Mistral | OpenAI | `https://api.mistral.ai/v1` | `pixtral-large-latest` |
| Together AI | OpenAI | `https://api.together.xyz/v1` | `meta-llama/Llama-4-Maverick-17B-128E-Instruct-FP8` |
| Ollama Local | OpenAI | `http://localhost:11434/v1` | `qwen2.5vl` |
| Custom | OpenAI (or Anthropic) | `http://localhost:11434/v1` | `qwen2.5vl` |

You can override the model, base URL and format for each provider. **Ollama Local** needs no key and has no rate limits: install Ollama and run `ollama pull qwen2.5vl`. **Custom** works with Ollama, LM Studio, vLLM, llama.cpp or any other OpenAI-compatible server; a key is optional.

## Thinking

Each provider has a **Thinking** setting: Auto, Off, Low, Medium, High or Max. Glide maps it to each provider's parameter:

| Provider | Parameter |
|---|---|
| Anthropic (current models) | Adaptive thinking with `output_config.effort` |
| Anthropic (legacy models) | `thinking.budget_tokens` |
| OpenRouter | `reasoning.effort`, or `reasoning.enabled: false` for Off |
| OpenAI | `reasoning_effort` |
| ChatGPT (plan) | `reasoning.effort`; Auto uses `low` for speed |
| NVIDIA NIM | `chat_template_kwargs.enable_thinking` |
| Gemini | `extra_body.google.thinking_config` (`thinking_level`, or `thinking_budget` on older models) |

On **Auto** or **Off**, Gemini and NVIDIA NIM run in low-latency mode: thinking off (minimal on Gemini 3) and temperature 0.1. If a model rejects a thinking setting with HTTP 400, set it back to Auto.

## Retries and failover

- **HTTP 429** is never retried, and never fails over. The task stops at once, and the HUD shows the `Retry-After` seconds, or the provider’s rate-limit message.
- **HTTP 5xx** is retried after 1.5 s, 4 s and 8 s.
- **Gemini to NVIDIA failover.** When Gemini is the active provider and an NVIDIA key is set (in the Keychain or as `NVIDIA_API_KEY`), Gemini requests fail fast after 4 s. A failed turn (other than a 429) is then retried on the NVIDIA model from Settings (by default the one in the table above). If that fails too, the turn goes back to Gemini without the 4 s limit.

## Choosing a model

Fast vision models (Gemini Flash Lite, Llama 4 Scout on Groq) keep each turn around 2 seconds. Larger models (Claude Sonnet, GPT-4.1) are better at long or ambiguous tasks.
