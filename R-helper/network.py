"""TensorFlow 2.14 implementation of the rainfall and site-embedding model."""

import numpy as np
import tensorflow as tf
from tensorflow import keras
from tensorflow.keras import layers


def model_inputs(features, site, topic):
    return {
        "rain_input": np.asarray(features, dtype=np.float32),
        "site_input": np.asarray(site, dtype=np.int32).reshape(-1, 1),
        "topic_input": np.asarray(topic, dtype=np.int32).reshape(-1, 1),
    }


def embedding_layer(inputs, categories, name):
    embedded = layers.Embedding(categories, 3, name=name)(inputs)
    return layers.Flatten()(embedded)


def learning_rate(epoch, rate):
    if epoch > 0 and epoch % 5 == 0:
        return rate * 0.5
    return rate


def fit_candidate(features, site, topic, response, weights, epochs, seed):
    keras.backend.clear_session()
    keras.utils.set_random_seed(int(seed))
    tf.config.experimental.enable_op_determinism()
    rain_input = keras.Input(shape=(features.shape[1],), name="rain_input")
    site_input = keras.Input(shape=(1,), dtype="int32", name="site_input")
    topic_input = keras.Input(shape=(1,), dtype="int32", name="topic_input")
    site_embedding = embedding_layer(site_input, int(np.max(site)) + 1, "site_embedding")
    topic_embedding = embedding_layer(topic_input, int(np.max(topic)) + 1, "topic_embedding")
    embeddings = layers.Concatenate()([site_embedding, topic_embedding])
    x = layers.Concatenate()([rain_input, embeddings])
    x = layers.BatchNormalization()(x)
    for units in (80, 60):
        x = layers.Dense(units, activation="elu")(x)
        x = layers.BatchNormalization()(x)
        x = layers.Dropout(0.3)(x)
    x = layers.Dense(20, activation="elu")(x)
    model = keras.Model([rain_input, site_input, topic_input], layers.Dense(1)(x))
    model.compile(optimizer=keras.optimizers.Adam(learning_rate=0.02), loss="mae",
                  metrics=["mae"], weighted_metrics=[])
    history = model.fit(
        model_inputs(features, site, topic),
        np.asarray(response, dtype=np.float32),
        sample_weight=np.asarray(weights, dtype=np.float32),
        epochs=int(epochs),
        batch_size=32,
        validation_split=0.2,
        callbacks=[keras.callbacks.LearningRateScheduler(learning_rate)],
        verbose=0,
    )
    validation_loss = float(history.history["val_loss"][-1])
    if not np.isfinite(validation_loss):
        raise ValueError("Training produced a non-finite validation loss.")
    return {"model": model, "validation_loss": validation_loss}


def predict_rows(model, features, site, topic):
    predictions = model.predict(model_inputs(features, site, topic), batch_size=512, verbose=0)
    if not np.all(np.isfinite(predictions)):
        raise ValueError("The model produced non-finite predictions.")
    return predictions.ravel()


def load_network(path):
    return keras.models.load_model(path, compile=False)
