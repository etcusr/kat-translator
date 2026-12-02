"""Bijective key-only mapping. No tensor transforms/casts/writes."""
import re
NATIVE_PREFIX='model.'
SERIAL_PREFIX='model.language_model.'
NATIVE_KEY_MAPPING={r'^model\.language_model\.':'model.'}
def serialized_key(native_key,namespace):
 assert namespace in ['NATIVE_CAUSAL','CONDITIONAL_LANGUAGE_ONLY']
 if namespace=='CONDITIONAL_LANGUAGE_ONLY'and native_key.startswith(NATIVE_PREFIX):return SERIAL_PREFIX+native_key[len(NATIVE_PREFIX):]
 return native_key
def native_key(serialized,namespace):
 assert namespace in ['NATIVE_CAUSAL','CONDITIONAL_LANGUAGE_ONLY']
 if namespace=='CONDITIONAL_LANGUAGE_ONLY'and serialized.startswith(SERIAL_PREFIX):return NATIVE_PREFIX+serialized[len(SERIAL_PREFIX):]
 return serialized
def validate_index(index,expected_native,namespace):
 converted={native_key(k,namespace):v for k,v in index.items()}
 assert len(index)==len(converted)==len(expected_native)==693 and set(converted)==set(expected_native)
 assert all(serialized_key(native_key(k,namespace),namespace)==k for k in index)
 assert not any(k.startswith('model.visual.')for k in index),'LANGUAGE_ONLY_INDEX_REQUIRED'
 return converted
