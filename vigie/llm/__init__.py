"""LLM provider factory."""

from vigie.llm.anthropic_provider import AnthropicProvider
from vigie.llm.base import LLMProvider
from vigie.llm.ollama_provider import OllamaProvider
from vigie.models import VigieSettings


def get_llm_provider() -> LLMProvider:
    """Instantiate the configured LLMProvider from DB settings or env defaults."""
    cfg = VigieSettings.get_effective_config()
    provider_name = cfg["llm_provider"]
    model = cfg["llm_model"]
    timeout = cfg["llm_timeout"]

    if provider_name == "ollama":
        return OllamaProvider(base_url=cfg["ollama_base_url"], model=model, timeout=timeout)
    if provider_name == "anthropic":
        return AnthropicProvider(api_key=cfg["anthropic_api_key"], model=model, timeout=timeout)

    raise ValueError(f"Unsupported LLM provider: {provider_name}")
