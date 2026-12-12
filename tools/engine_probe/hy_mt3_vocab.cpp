// Manual research probe. Each request is a special flag, byte count, LF and raw bytes.
#include "llama.h"
#include <iostream>
#include <string>
#include <vector>

static bool probe(const llama_vocab * vocab, const std::string & text, bool special) {
    std::vector<llama_token> ids(text.size() + 1);
    const int n = llama_tokenize(vocab, text.data(), text.size(), ids.data(), ids.size(), false, special);
    if (n < 0) return false;
    std::vector<char> bytes(text.size());
    const int len = llama_detokenize(vocab, ids.data(), n, bytes.data(), bytes.size(), false, special);
    const bool exact = len == int(text.size()) && text == std::string(bytes.data(), len);
    int attrs = 0;
    std::cout << "{\"ids\":[";
    for (int i = 0; i < n; ++i) {
        attrs |= llama_vocab_get_attr(vocab, ids[i]);
        std::cout << (i ? "," : "") << ids[i];
    }
    std::cout << "],\"attrs\":" << attrs << ",\"exact\":" << exact
              << ",\"unknown\":" << bool(attrs & LLAMA_TOKEN_ATTR_UNKNOWN)
              << ",\"control\":" << bool(attrs & LLAMA_TOKEN_ATTR_CONTROL) << "}\n";
    return true;
}

int main(int argc, char ** argv) {
    if (argc != 2) return 1;
    llama_backend_init();
    auto params = llama_model_default_params();
    params.vocab_only = true;
    auto * model = llama_model_load_from_file(argv[1], params);
    if (!model) return 1;
    const auto * vocab = llama_model_get_vocab(model);
    if (!vocab) return 1;
    std::cout << '[' << llama_vocab_bos(vocab) << ',' << llama_vocab_eos(vocab) << "]\n";
    bool special;
    int size;
    while (std::cin >> special >> size) {
        if (size <= 0 || std::cin.get() != '\n') return 1;
        std::string text(size, '\0');
        if (!std::cin.read(&text[0], size) || !probe(vocab, text, special)) return 1;
    }
    llama_model_free(model);
    llama_backend_free();
    return std::cin.eof() && std::cout ? 0 : 1;
}
