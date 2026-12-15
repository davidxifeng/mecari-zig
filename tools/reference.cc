// Native benchmark and differential oracle for the upstream Mecari analyzers.
#include <chrono>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <type_traits>
#include <vector>

#include "mecari/input_normalization.h"
#include "mecari/japanese_analyzer_linear.h"
#include "mecari/japanese_analyzer_linear_pron_only.h"
#include "mecari/japanese_lattice_mecari_pron_only.h"
using namespace mecari;
using Clock = std::chrono::steady_clock;
template <class L, class A>
void run(A& analyzer, int repeat) {
  std::vector<std::string> lines;
  for (std::string s; getline(std::cin, s);) lines.push_back(s);
  size_t count = 0;
  auto start = Clock::now();
  for (int i = -1; i < repeat; i++) {
    if (i == 0) start = Clock::now();
    for (auto& line : lines) {
      auto text = NormalizeAndRewrite(line).value();
      L lattice;
      auto path = analyzer.Analyze(text, &lattice, nullptr).value();
      if constexpr (std::is_same_v<L, JapaneseLatticeMecari>) {
        if (!analyzer.PredictAccents(&lattice, path, nullptr).ok())
          std::abort();
      }
      count += path.size();
      if (!repeat) {
        for (auto* n : path) {
          std::cout << n->surface() << "\t" << n->concat_pron();
          if constexpr (std::is_same_v<L, JapaneseLatticeMecari>) {
            for (const auto& sub : n->subnodes) {
              const auto* label = sub.accent_label;
              std::cout << "\t" << sub.pron();
              if (label && label->has_predicted_accent())
                std::cout << (label->predicted_begin_group() ? '^' : '>')
                          << +label->predicted_type();
            }
          }
          std::cout << "\n";
        }
        std::cout << "EOS\n";
      }
    }
  }
  if (repeat)
    std::cerr << count << " tokens incl warmup, "
              << std::chrono::duration<double, std::micro>(Clock::now() - start)
                         .count() /
                     (repeat * lines.size())
              << " us/sentence\n";
}
int main(int argc, char** argv) {
  if (argc < 2) return 1;
  std::ifstream f(argv[1], std::ios::binary);
  if (!f) return 1;
  f.seekg(0, std::ios::end);
  std::string data(static_cast<size_t>(f.tellg()), 0);
  f.seekg(0);
  if (!f.read(data.data(), data.size()) || data.size() < 8) return 1;
  int repeat = argc > 2 ? std::stoi(argv[2]) : 0;
  auto start = Clock::now();
  auto log_init = [&] {
    if (repeat)
      std::cerr << std::chrono::duration_cast<std::chrono::microseconds>(
                       Clock::now() - start)
                       .count()
                << " us model init\n";
  };
  if (data.substr(4, 4) == "MJLL") {
    JapaneseAnalyzerLinear<> a(
        OwnedJapaneseAnalyzerLinearResources::BuildFromRoot(data.data())
            .value());
    log_init();
    run<JapaneseLatticeMecari>(a, repeat);
  } else {
    JapaneseAnalyzerLinearPronOnly<JapaneseLatticeMecariPronOnly> a(
        OwnedJapaneseAnalyzerLinearPronOnlyResources::BuildFromRoot(data.data())
            .value());
    log_init();
    run<JapaneseLatticeMecariPronOnly>(a, repeat);
  }
}
