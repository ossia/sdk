// score_alloc.dll as shipped in the SDK.
//
// The SDK's libc++.dll is built without operator new/delete and exports them
// as forwarders to score_alloc.dll (libcxx-forwarders.def), so that score can
// put its own allocator behind them: score deploys its score_alloc.dll
// (snmalloc, ossia/score src/app/Allocator) next to score.exe, and the loader
// takes it from the application directory first.
//
// This one serves every other program that loads the SDK's libc++.dll: the
// toolchain (clang, lld, moc, rcc...), whatever is built with it, and score
// built with SCORE_ALLOCATOR=system. It behaves as stock libc++abi
// (stdlib_new_delete.cpp, libcxx/src/include/aligned_alloc.h): malloc/free,
// _aligned_malloc/_aligned_free for every align_val_t form, the new_handler
// loop, std::bad_alloc. Its C API is the UCRT functions of the same name, so
// that a module that maps its malloc family onto score_alloc.dll keeps the
// UCRT heap of every other module.
//
// It must not import libc++.dll (which imports it): the new_handler and
// std::bad_alloc come from libc++.dll by name, when first needed. Built with
// -fno-exceptions -funwind-tables: the exception libc++.dll throws unwinds
// through these frames. The nothrow operator new that libc++.dll exports are
// libc++.dll's own (libcxx_nothrow_new.cc), which can catch; the ones here
// only serve modules that import score_alloc.dll directly.
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <malloc.h>
#include <new>

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#define SCORE_ALLOC_API extern "C" __declspec(dllexport)

namespace
{
using new_handler_fn = void (*)();
using nothrow_new_fn = void* (*)(std::size_t, const std::nothrow_t&) noexcept;
using nothrow_aligned_new_fn
    = void* (*)(std::size_t, std::align_val_t, const std::nothrow_t&) noexcept;

template <typename F>
F cxx_runtime_function(std::atomic<F>& cache, const char* name) noexcept
{
  F f = cache.load(std::memory_order_acquire);
  if(!f)
  {
    if(HMODULE m = GetModuleHandleW(L"libc++.dll"))
      f = reinterpret_cast<F>(reinterpret_cast<void*>(GetProcAddress(m, name)));
    if(f)
      cache.store(f, std::memory_order_release);
  }
  return f;
}

std::atomic<new_handler_fn (*)()> g_get_new_handler{nullptr};
std::atomic<void (*)()> g_throw_bad_alloc{nullptr};

new_handler_fn current_new_handler() noexcept
{
  auto get = cxx_runtime_function(g_get_new_handler, "_ZSt15get_new_handlerv");
  return get ? get() : nullptr;
}

[[noreturn]] void throw_bad_alloc()
{
  if(auto thr = cxx_runtime_function(g_throw_bad_alloc, "_ZSt17__throw_bad_allocv"))
    thr();
  std::abort();
}

// libc++.dll's nothrow operator new, if it is not this module's: a libc++.dll
// that forwards them here would recurse.
template <typename F>
F libcxx_nothrow(std::atomic<F>& cache, const char* name) noexcept
{
  F f = cxx_runtime_function(cache, name);
  if(!f)
    return nullptr;
  HMODULE self{}, owner{};
  GetModuleHandleExW(
      GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
      reinterpret_cast<LPCWSTR>(&g_get_new_handler), &self);
  GetModuleHandleExW(
      GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
      reinterpret_cast<LPCWSTR>(reinterpret_cast<void*>(f)), &owner);
  return owner && owner != self ? f : nullptr;
}

std::atomic<nothrow_new_fn> g_nothrow_new{nullptr};
std::atomic<nothrow_new_fn> g_nothrow_new_array{nullptr};
std::atomic<nothrow_aligned_new_fn> g_nothrow_new_aligned{nullptr};
std::atomic<nothrow_aligned_new_fn> g_nothrow_new_aligned_array{nullptr};

// stdlib_new_delete.cpp: operator_new_impl
void* malloc_impl(std::size_t n) noexcept
{
  return std::malloc(n == 0 ? 1 : n);
}

// stdlib_new_delete.cpp: operator_new_aligned_impl; __libcpp_aligned_alloc is
// _aligned_malloc on Windows for every alignment.
void* aligned_impl(std::size_t n, std::size_t align) noexcept
{
  if(align < sizeof(void*))
    align = sizeof(void*);
  return _aligned_malloc(n == 0 ? 1 : n, align);
}

void* cxx_alloc(std::size_t n)
{
  for(;;)
  {
    if(void* p = malloc_impl(n))
      return p;
    new_handler_fn nh = current_new_handler();
    if(!nh)
      throw_bad_alloc();
    nh();
  }
}

void* cxx_alloc_aligned(std::size_t n, std::size_t align)
{
  for(;;)
  {
    if(void* p = aligned_impl(n, align))
      return p;
    new_handler_fn nh = current_new_handler();
    if(!nh)
      throw_bad_alloc();
    nh();
  }
}

// A new_handler may throw; only libc++.dll can catch it. Without a handler
// the first failure is final, as in stock libc++abi.
void* cxx_alloc_nothrow(std::size_t n, std::atomic<nothrow_new_fn>& cache, const char* name) noexcept
{
  if(void* p = malloc_impl(n))
    return p;
  if(!current_new_handler())
    return nullptr;
  if(auto f = libcxx_nothrow(cache, name))
    return f(n, std::nothrow_t{}); // std::nothrow is an object of libc++.dll
  return nullptr;
}

void* cxx_alloc_aligned_nothrow(
    std::size_t n, std::align_val_t a, std::atomic<nothrow_aligned_new_fn>& cache,
    const char* name) noexcept
{
  if(void* p = aligned_impl(n, std::size_t(a)))
    return p;
  if(!current_new_handler())
    return nullptr;
  if(auto f = libcxx_nothrow(cache, name))
    return f(n, a, std::nothrow_t{});
  return nullptr;
}
}

// The 20 replaceable signatures of [new.delete], exported by score_alloc.def.
void* operator new(std::size_t n)
{
  return cxx_alloc(n);
}
void* operator new[](std::size_t n)
{
  return cxx_alloc(n);
}
void* operator new(std::size_t n, const std::nothrow_t&) noexcept
{
  return cxx_alloc_nothrow(n, g_nothrow_new, "_ZnwyRKSt9nothrow_t");
}
void* operator new[](std::size_t n, const std::nothrow_t&) noexcept
{
  return cxx_alloc_nothrow(n, g_nothrow_new_array, "_ZnayRKSt9nothrow_t");
}
void* operator new(std::size_t n, std::align_val_t a)
{
  return cxx_alloc_aligned(n, std::size_t(a));
}
void* operator new[](std::size_t n, std::align_val_t a)
{
  return cxx_alloc_aligned(n, std::size_t(a));
}
void* operator new(std::size_t n, std::align_val_t a, const std::nothrow_t&) noexcept
{
  return cxx_alloc_aligned_nothrow(
      n, a, g_nothrow_new_aligned, "_ZnwySt11align_val_tRKSt9nothrow_t");
}
void* operator new[](std::size_t n, std::align_val_t a, const std::nothrow_t&) noexcept
{
  return cxx_alloc_aligned_nothrow(
      n, a, g_nothrow_new_aligned_array, "_ZnaySt11align_val_tRKSt9nothrow_t");
}
void operator delete(void* p) noexcept
{
  std::free(p);
}
void operator delete[](void* p) noexcept
{
  std::free(p);
}
void operator delete(void* p, std::size_t) noexcept
{
  std::free(p);
}
void operator delete[](void* p, std::size_t) noexcept
{
  std::free(p);
}
void operator delete(void* p, const std::nothrow_t&) noexcept
{
  std::free(p);
}
void operator delete[](void* p, const std::nothrow_t&) noexcept
{
  std::free(p);
}
void operator delete(void* p, std::align_val_t) noexcept
{
  _aligned_free(p);
}
void operator delete[](void* p, std::align_val_t) noexcept
{
  _aligned_free(p);
}
void operator delete(void* p, std::size_t, std::align_val_t) noexcept
{
  _aligned_free(p);
}
void operator delete[](void* p, std::size_t, std::align_val_t) noexcept
{
  _aligned_free(p);
}
void operator delete(void* p, std::align_val_t, const std::nothrow_t&) noexcept
{
  _aligned_free(p);
}
void operator delete[](void* p, std::align_val_t, const std::nothrow_t&) noexcept
{
  _aligned_free(p);
}

// C API of score/tools/AllocatorABIWindows.h (score), UCRT behind every entry.
SCORE_ALLOC_API void* score_alloc_malloc(size_t size)
{
  return std::malloc(size);
}
SCORE_ALLOC_API void* score_alloc_calloc(size_t n, size_t size)
{
  return std::calloc(n, size);
}
SCORE_ALLOC_API void* score_alloc_realloc(void* p, size_t size)
{
  return std::realloc(p, size);
}
SCORE_ALLOC_API void score_alloc_free(void* p)
{
  std::free(p);
}
SCORE_ALLOC_API size_t score_alloc_msize(void* p)
{
  return _msize(p);
}
SCORE_ALLOC_API void* score_alloc_recalloc(void* p, size_t n, size_t size)
{
  return _recalloc(p, n, size);
}
SCORE_ALLOC_API void* score_alloc_expand(void* p, size_t size)
{
  return _expand(p, size);
}
SCORE_ALLOC_API void* score_alloc_aligned_malloc(size_t size, size_t align)
{
  return _aligned_malloc(size, align);
}
SCORE_ALLOC_API void* score_alloc_aligned_realloc(void* p, size_t size, size_t align)
{
  return _aligned_realloc(p, size, align);
}
SCORE_ALLOC_API void*
score_alloc_aligned_recalloc(void* p, size_t n, size_t size, size_t align)
{
  return _aligned_recalloc(p, n, size, align);
}
SCORE_ALLOC_API void score_alloc_aligned_free(void* p)
{
  _aligned_free(p);
}
SCORE_ALLOC_API size_t score_alloc_aligned_msize(void* p, size_t align, size_t offset)
{
  return _aligned_msize(p, align, offset);
}
SCORE_ALLOC_API void* score_alloc_aligned_offset_malloc(size_t size, size_t align, size_t off)
{
  return _aligned_offset_malloc(size, align, off);
}
SCORE_ALLOC_API void*
score_alloc_aligned_offset_realloc(void* p, size_t size, size_t align, size_t off)
{
  return _aligned_offset_realloc(p, size, align, off);
}
SCORE_ALLOC_API void* score_alloc_aligned_offset_recalloc(
    void* p, size_t n, size_t size, size_t align, size_t off)
{
  return _aligned_offset_recalloc(p, n, size, align, off);
}
// Nothing here is score's heap.
SCORE_ALLOC_API int score_alloc_owns(const void*)
{
  return 0;
}

struct score_alloc_statistics_t
{
  size_t forwarded_frees;
  size_t forwarded_sizes;
  size_t kept_committed;
};
SCORE_ALLOC_API score_alloc_statistics_t score_alloc_statistics(void)
{
  return {};
}

// Must match struct score_alloc_table, SCORE_ALLOC_TABLE_VERSION 2.
struct score_alloc_table
{
  uint32_t abi_version;
  uint32_t struct_size;
  void* (*malloc)(size_t);
  void* (*calloc)(size_t, size_t);
  void* (*realloc)(void*, size_t);
  void (*free)(void*);
  size_t (*msize)(void*);
  void* (*recalloc)(void*, size_t, size_t);
  void* (*expand)(void*, size_t);
  void* (*aligned_malloc)(size_t, size_t);
  void* (*aligned_realloc)(void*, size_t, size_t);
  void* (*aligned_recalloc)(void*, size_t, size_t, size_t);
  void (*aligned_free)(void*);
  size_t (*aligned_msize)(void*, size_t, size_t);
  // Version 2
  int (*owns)(const void*);
  void* (*aligned_offset_malloc)(size_t, size_t, size_t);
  void* (*aligned_offset_realloc)(void*, size_t, size_t, size_t);
  void* (*aligned_offset_recalloc)(void*, size_t, size_t, size_t, size_t);
};

namespace
{
constexpr score_alloc_table g_table{
    2u,
    sizeof(score_alloc_table),
    score_alloc_malloc,
    score_alloc_calloc,
    score_alloc_realloc,
    score_alloc_free,
    score_alloc_msize,
    score_alloc_recalloc,
    score_alloc_expand,
    score_alloc_aligned_malloc,
    score_alloc_aligned_realloc,
    score_alloc_aligned_recalloc,
    score_alloc_aligned_free,
    score_alloc_aligned_msize,
    score_alloc_owns,
    score_alloc_aligned_offset_malloc,
    score_alloc_aligned_offset_realloc,
    score_alloc_aligned_offset_recalloc};
}

SCORE_ALLOC_API const score_alloc_table* score_alloc_get_table(void)
{
  return &g_table;
}
