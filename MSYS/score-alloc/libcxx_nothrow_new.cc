// The nothrow operator new of the rebuilt libc++.dll, linked into it by
// libcxx-score-alloc.sh. A copy of libc++abi's stdlib_new_delete.cpp with
// exceptions enabled: call the replaceable throwing operator new (forwarded to
// score_alloc.dll) and turn whatever it or the new_handler throws into null.
#include <cstddef>
#include <new>

#define SCORE_LIBCXX_EXPORT __declspec(dllexport)

SCORE_LIBCXX_EXPORT void* operator new(std::size_t size, const std::nothrow_t&) noexcept
{
  void* p = nullptr;
  try
  {
    p = ::operator new(size);
  }
  catch(...)
  {
  }
  return p;
}

SCORE_LIBCXX_EXPORT void* operator new[](std::size_t size, const std::nothrow_t&) noexcept
{
  void* p = nullptr;
  try
  {
    p = ::operator new[](size);
  }
  catch(...)
  {
  }
  return p;
}

SCORE_LIBCXX_EXPORT void*
operator new(std::size_t size, std::align_val_t alignment, const std::nothrow_t&) noexcept
{
  void* p = nullptr;
  try
  {
    p = ::operator new(size, alignment);
  }
  catch(...)
  {
  }
  return p;
}

SCORE_LIBCXX_EXPORT void*
operator new[](std::size_t size, std::align_val_t alignment, const std::nothrow_t&) noexcept
{
  void* p = nullptr;
  try
  {
    p = ::operator new[](size, alignment);
  }
  catch(...)
  {
  }
  return p;
}
