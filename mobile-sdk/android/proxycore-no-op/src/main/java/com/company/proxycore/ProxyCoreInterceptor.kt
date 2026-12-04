package com.company.proxycore

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Release no-op OkHttp Interceptor that forwards requests untouched.
 */
class ProxyCoreInterceptor : Interceptor {
    @Throws(IOException::class)
    override fun intercept(chain: Interceptor.Chain): Response {
        return chain.proceed(chain.request())
    }
}

/**
 * Release no-op network interceptor that forwards requests untouched.
 */
class ProxyCoreNetworkInterceptor : Interceptor {
    @Throws(IOException::class)
    override fun intercept(chain: Interceptor.Chain): Response {
        return chain.proceed(chain.request())
    }
}
