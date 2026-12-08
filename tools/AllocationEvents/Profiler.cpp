#include <windows.h>
#include <cor.h>
#include <corprof.h>
#include <wrl.h>
#include <atomic>
#include <cstdio>

using namespace Microsoft::WRL;

class __declspec(uuid("4F73F80F-26AF-46F3-91B0-D591DF83F757")) AllocationEvents final :
    public RuntimeClass<RuntimeClassFlags<ClassicCom>,
        ChainInterfaces<ICorProfilerCallback3, ICorProfilerCallback2, ICorProfilerCallback>>
{
    ComPtr<ICorProfilerInfo12> info;
    EVENTPIPE_EVENT allocated{};
    std::atomic<UINT64> callbacks{}, errors{};

public:
    HRESULT STDMETHODCALLTYPE Initialize(IUnknown* runtime) override
    {
        HRESULT hr = runtime->QueryInterface(IID_PPV_ARGS(&info));
        if (FAILED(hr)) return hr;
        EVENTPIPE_PROVIDER provider{};
        hr = info->EventPipeCreateProvider(L"AllocationLab-Objects", &provider);
        if (FAILED(hr)) return hr;
        COR_PRF_EVENTPIPE_PARAM_DESC fields[] = {
            {COR_PRF_EVENTPIPE_UINT64, 0, L"ClassId"},
            {COR_PRF_EVENTPIPE_UINT64, 0, L"Size"},
            {COR_PRF_EVENTPIPE_UINT64, 0, L"Ordinal"}
        };
        hr = info->EventPipeDefineEvent(provider, L"ObjectAllocated", 1, 1, 1,
            COR_PRF_EVENTPIPE_INFORMATIONAL, 0, TRUE, ARRAYSIZE(fields), fields, &allocated);
        if (FAILED(hr)) return hr;
        return info->SetEventMask(COR_PRF_ENABLE_OBJECT_ALLOCATED | COR_PRF_MONITOR_OBJECT_ALLOCATED);
    }

    HRESULT STDMETHODCALLTYPE ObjectAllocated(ObjectID object, ClassID type) override
    {
        UINT64 ordinal = 1 + callbacks.fetch_add(1, std::memory_order_relaxed);
        SIZE_T size = 0;
        HRESULT hr = info->GetObjectSize2(object, &size);
        if (SUCCEEDED(hr))
        {
            static_assert(sizeof(size) == 8 && sizeof(type) == 8, "Build for x64");
            COR_PRF_EVENT_DATA fields[] = {
                {reinterpret_cast<UINT64>(&type), sizeof(type), 0},
                {reinterpret_cast<UINT64>(&size), sizeof(size), 0},
                {reinterpret_cast<UINT64>(&ordinal), sizeof(ordinal), 0}
            };
            hr = info->EventPipeWriteEvent(allocated, ARRAYSIZE(fields), fields, nullptr, nullptr);
        }
        if (FAILED(hr)) errors.fetch_add(1, std::memory_order_relaxed);
        return S_OK;
    }

    HRESULT STDMETHODCALLTYPE Shutdown() override
    {
        std::fprintf(stderr, "allocationCallbacks=%llu writeOrSizeErrors=%llu\n",
            callbacks.load(), errors.load());
        info.Reset();
        return S_OK;
    }

    // Required COM methods for notification categories this profiler does not subscribe to.
    #include "UnusedCallbacks.inc"
};

STDAPI DllGetClassObject(
    REFCLSID clsid, REFIID iid, void** result)
{
    *result = nullptr;
    if (clsid != __uuidof(AllocationEvents)) return CLASS_E_CLASSNOTAVAILABLE;
    auto factory = Make<SimpleClassFactory<AllocationEvents>>();
    return factory ? factory->QueryInterface(iid, result) : E_OUTOFMEMORY;
}
