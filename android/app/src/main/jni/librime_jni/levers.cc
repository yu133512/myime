// SPDX-FileCopyrightText: 2015 - 2024 Rime community
//
// SPDX-License-Identifier: GPL-3.0-or-later

#include <rime_levers_api.h>

#include "jni-utils.h"
#include "objconv.h"

static RimeLeversApi* rime_get_levers_api() {
  auto* api = rime_get_api();
  auto* module = api && api->find_module ? api->find_module("levers") : nullptr;
  return module && module->get_api ? (RimeLeversApi*)module->get_api() : nullptr;
}

// Called on the Rime dispatcher with the normal session closed.
extern "C" JNIEXPORT jboolean JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_beginSnapshotWorkspace(
    JNIEnv* env, jclass, jstring shared_dir, jstring user_dir) {
  auto* api = rime_get_api();
  if (!api || !shared_dir || !user_dir || !api->initialize ||
      !api->deployer_initialize || !RIME_API_AVAILABLE(api, run_task)) {
    return JNI_FALSE;
  }
  CString shared(env, shared_dir);
  if (!*shared) return JNI_FALSE;
  CString user(env, user_dir);
  if (!*user) return JNI_FALSE;
  RIME_STRUCT(RimeTraits, traits);
  traits.shared_data_dir = *shared;
  traits.user_data_dir = *user;
  traits.distribution_name = "Trime";
  traits.distribution_code_name = "trime";
  try {
    api->initialize(&traits);
    api->deployer_initialize(&traits);
    return api->run_task("installation_update");
  } catch (...) {
    return JNI_FALSE;
  }
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_snapshotDirectory(
    JNIEnv* env, jclass) {
  char directory[4096]{};
  auto* api = rime_get_api();
  if (!api || !RIME_API_AVAILABLE(api, get_user_data_sync_dir)) return nullptr;
  try {
    api->get_user_data_sync_dir(directory, sizeof(directory) - 1);
    return directory[0] ? env->NewStringUTF(directory) : nullptr;
  } catch (...) {
    return nullptr;
  }
}

class SwitcherSettings {
 public:
  SwitcherSettings()
      : levers(rime_get_levers_api()),
        switcher(rime_get_levers_api()->switcher_settings_init()) {
    levers->load_settings((RimeCustomSettings*)switcher);
  }
  ~SwitcherSettings() {
    if (switcher)
      levers->custom_settings_destroy((RimeCustomSettings*)switcher);
  }

  std::vector<SchemaItem> availableSchemas() {
    std::vector<SchemaItem> result;
    RimeSchemaList list{};
    if (levers->get_available_schema_list(switcher, &list)) {
      result = SchemaItem::fromCList(list);
      levers->schema_list_destroy(&list);
    }
    return std::move(result);
  }

  std::vector<SchemaItem> selectedSchemas() {
    std::vector<SchemaItem> result;
    RimeSchemaList list{};
    if (levers->get_selected_schema_list(switcher, &list)) {
      result = SchemaItem::fromCList(list);
      levers->schema_list_destroy(&list);
    }
    return std::move(result);
  }

  bool selectSchemas(const std::vector<std::string>& schemas) {
    auto length = schemas.size();
    const char** input = new const char*[length];
    int i = 0;
    for (const auto& id : schemas) {
      input[i++] = id.c_str();
    }
    bool result =
        levers->select_schemas(switcher, input, static_cast<int>(length));
    if (result) {
      levers->save_settings((RimeCustomSettings*)switcher);
    }
    delete[] input;
    return result;
  }

  std::vector<std::string> userDictList() {
    std::vector<std::string> result;
    RimeUserDictIterator iter{};
    if (levers->user_dict_iterator_init(&iter)) {
      while (true) {
        auto name = levers->next_user_dict(&iter);
        if (!name) break;
        result.emplace_back(name);
      }
      levers->user_dict_iterator_destroy(&iter);
    }
    return result;
  }

  int exportUserDict(std::string_view dictName, std::string_view textFile) {
    return levers->export_user_dict(dictName.data(), textFile.data());
  }

  int importUserDict(std::string_view dictName, std::string_view textFile) {
    return levers->import_user_dict(dictName.data(), textFile.data());
  }

 private:
  RimeLeversApi* levers;
  RimeSwitcherSettings* switcher;
};

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_osfans_trime_core_Rime_getAvailableRimeSchemaList(JNIEnv* env,
                                                           jclass /* thiz */) {
  SwitcherSettings switcher;
  return rimeSchemaListToJObjectArray(env, switcher.availableSchemas());
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_osfans_trime_core_Rime_getSelectedRimeSchemaList(JNIEnv* env,
                                                          jclass /* thiz */) {
  SwitcherSettings switcher;
  return rimeSchemaListToJObjectArray(env, switcher.selectedSchemas());
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_osfans_trime_core_Rime_selectRimeSchemas(JNIEnv* env,
                                                  jclass /* thiz */,
                                                  jobjectArray array) {
  SwitcherSettings switcher;
  return switcher.selectSchemas(stringArrayToStringVector(env, array));
}

extern "C" JNIEXPORT jobjectArray JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_getUserDictList(
    JNIEnv* env, jclass clazz) {
  SwitcherSettings switcher;
  return stringVectorToJStringArray(env, switcher.userDictList());
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_backupUserDict(
    JNIEnv* env, jclass clazz, jstring dict_name) {
  auto* levers = rime_get_levers_api();
  CString name(env, dict_name);
  if (!levers || !levers->backup_user_dict || !*name) return JNI_FALSE;
  try {
    return levers->backup_user_dict(*name);
  } catch (...) {
    return JNI_FALSE;
  }
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_restoreUserDict(
    JNIEnv* env, jclass clazz, jstring snapshot_file) {
  auto* levers = rime_get_levers_api();
  CString path(env, snapshot_file);
  if (!levers || !levers->restore_user_dict || !*path) return JNI_FALSE;
  try {
    return levers->restore_user_dict(*path);
  } catch (...) {
    return JNI_FALSE;
  }
}

extern "C" JNIEXPORT jint JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_exportUserDict(
    JNIEnv* env, jclass clazz, jstring dict_name, jstring text_file) {
  SwitcherSettings switcher;
  return switcher.exportUserDict(*CString(env, dict_name),
                                 *CString(env, text_file));
}

extern "C" JNIEXPORT jint JNICALL
Java_com_osfans_trime_data_userdict_UserDictManager_importUserDict(
    JNIEnv* env, jclass clazz, jstring dict_name, jstring text_file) {
  SwitcherSettings switcher;
  return switcher.importUserDict(*CString(env, dict_name),
                                 *CString(env, text_file));
}
