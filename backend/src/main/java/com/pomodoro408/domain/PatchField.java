package com.pomodoro408.domain;

import com.fasterxml.jackson.core.JsonParser;
import com.fasterxml.jackson.databind.BeanProperty;
import com.fasterxml.jackson.databind.DeserializationContext;
import com.fasterxml.jackson.databind.JavaType;
import com.fasterxml.jackson.databind.JsonDeserializer;
import com.fasterxml.jackson.databind.JsonMappingException;
import com.fasterxml.jackson.databind.annotation.JsonDeserialize;
import com.fasterxml.jackson.databind.deser.ContextualDeserializer;
import java.io.IOException;

@JsonDeserialize(using = PatchField.PatchFieldDeserializer.class)
public final class PatchField<T> {

    private static final PatchField<?> ABSENT = new PatchField<>(false, null);

    private final boolean present;
    private final T value;

    private PatchField(boolean present, T value) {
        this.present = present;
        this.value = value;
    }

    @SuppressWarnings("unchecked")
    public static <T> PatchField<T> absent() {
        return (PatchField<T>) ABSENT;
    }

    public static <T> PatchField<T> of(T value) {
        return new PatchField<>(true, value);
    }

    public static <T> PatchField<T> ofNullable(T value) {
        return value == null ? absent() : of(value);
    }

    public boolean isPresent() {
        return present;
    }

    public T getValue() {
        return value;
    }

    public T orElse(T fallback) {
        return present ? value : fallback;
    }

    public static final class PatchFieldDeserializer extends JsonDeserializer<PatchField<?>>
            implements ContextualDeserializer {

        private final JavaType valueType;

        public PatchFieldDeserializer() {
            this.valueType = null;
        }

        private PatchFieldDeserializer(JavaType valueType) {
            this.valueType = valueType;
        }

        @Override
        public JsonDeserializer<?> createContextual(DeserializationContext ctxt, BeanProperty property)
                throws JsonMappingException {
            JavaType wrapperType = property != null ? property.getType() : ctxt.getContextualType();
            JavaType innerType = wrapperType != null && wrapperType.containedTypeCount() > 0
                    ? wrapperType.containedType(0)
                    : ctxt.constructType(Object.class);
            return new PatchFieldDeserializer(innerType);
        }

        @Override
        public PatchField<?> deserialize(JsonParser p, DeserializationContext ctxt) throws IOException {
            Object value = ctxt.readValue(p, valueType);
            return PatchField.of(value);
        }

        @Override
        public PatchField<?> getNullValue(DeserializationContext ctxt) {
            return PatchField.of(null);
        }

        @Override
        public Object getAbsentValue(DeserializationContext ctxt) {
            return PatchField.absent();
        }
    }
}
