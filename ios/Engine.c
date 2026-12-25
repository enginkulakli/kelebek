#include <Python/Python.h>
#include "Engine.h"

char *KelebekExtract(const char *home, const char *executable, const char *identifier) {
    static int failed;
    if (failed) return NULL;
    if (!Py_IsInitialized()) {
        PyConfig cfg;
        PyConfig_InitIsolatedConfig(&cfg);
        cfg.write_bytecode = 0;
        cfg.install_signal_handlers = 0;
        failed = PyStatus_Exception(PyConfig_SetBytesString(&cfg, &cfg.home, home)) ||
                 PyStatus_Exception(PyConfig_SetBytesString(&cfg, &cfg.executable, executable)) ||
                 PyStatus_Exception(Py_InitializeFromConfig(&cfg));
        PyConfig_Clear(&cfg);
        if (failed) return NULL;
        PyEval_SaveThread();
    }
    PyGILState_STATE state = PyGILState_Ensure();
    PyObject *module = PyImport_ImportModule("kelebek_extract");
    PyObject *result = module ? PyObject_CallMethod(module, "resolve", "s", identifier) : NULL;
    const char *text = result ? PyUnicode_AsUTF8(result) : NULL;
    char *copy = text ? strdup(text) : NULL;
    Py_XDECREF(result);
    Py_XDECREF(module);
    PyErr_Clear();
    PyGILState_Release(state);
    return copy;
}
